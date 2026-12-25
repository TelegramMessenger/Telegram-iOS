# Account state sync (TelegramCore)

State sync is how an account's local Postbox keeps up with the server. Four mechanisms feed it: pushed updates
(`Api.Updates` from the network, or returned as an RPC result), `updates.getDifference` (the poll), channel recovery
(`updates.getChannelDifference`, `messages.getPeerDialogs`) and the account reset that follows
`updates.differenceTooLong`. `AccountStateManager` runs pushes, the poll, the account reset and the replays of view
polls as a queue of operations (`StateOperationQueue`) on one SwiftSignalKit queue; the asynchronous channel resets
(`ChannelResetCoordinator`) request and replay beside it, outside the queue (the audit's C1). Updates are interpreted
into an operation log (`AccountMutableState`) that is replayed in one Postbox transaction
(`FinalStateReplayer.applyReplay`). The notification extension runs the same code through two standalone calls that
never touch the operation queue. Paths are relative to `submodules/TelegramCore/` unless they start elsewhere.

`docs/state-sync-audit-2026-10.md` is a dated record of this code before the refactor (stages 0-5 and a stage of fixes):
use it for its issue ids (G*, Q*, C*, R*, D*) and their reasoning, not for names or `file:line` references. This map
describes the code as it is and is kept current: a change to state sync updates it in the same commit. The audit's names
map as follows. Operations: `pollDifference` -> `fetchDifference`; `collectUpdateGroups(groups, 0)` -> `batchUpdates`;
`collectUpdateGroups(groups, 2.0)` -> the payload-less `gapWait`; `processUpdateGroups` -> `processBatch`;
`pollCompletion` -> `stateBarrier`; `processEvents` -> `dispatchEvents`; `replayAsynchronouslyBuiltFinalState` ->
`replayPrebuilt`. The poll is `runFetchDifference` + `Impl.fetchAndApplyDifference(policy:)` + `applyDifferenceAnswer`,
its outcome tuple is `DifferenceOutcome`. The replay's `verifyTransaction`/`skipVerification`/`ignoreDate` are
`ReplayRejection.verify` and `ReplayPolicy`; `optimizedOperations` is `batchContentAndDeferStateOperations` +
`StateAdvance`; the pre-pass is `ReplayPrepass.prepare`, the post-loop work `ReplayContext.finalize`.
`AccountStateManagementUtils.swift` (the audit's "U"), `State/ChannelState.swift` and
`AccountFinalState.missingUpdatesFromChannels` no longer exist. The follow-up and stage plans reuse letters such as
C1-C9 and D1-D5 as TASK ids (`followups.md` cites them as "follow-up plan C1"), and the code's "owner decision D1" to D4
are the follow-up plan's owner decisions; those are not the audit's issue ids. The fixes plan's ids (C2, C3, C11, ...)
are the audit's.

## File layout

`Sources/State/` (state sync's files only):

- `AccountStateManager.swift`: the public `AccountStateManager` and its `Impl` (ingress, queue helpers,
  `startFirstOperation`, `finishPollCycle`, `fetchAndApplyDifference(policy:)`, `standalonePollDifference`),
  `defaultGapWaitTimeout`, `consecutiveResetDelay`, `messagesForNotification(...)`; `AccountStateManager+<Kind>.swift`
  (8 files): one runner per operation kind.
- `AccountStateEventHub.swift` (where events leave), `ChannelResetCoordinator.swift`, `UpdateMessageService.swift` (the
  network's update sink), `UpdateGroup.swift`, `DifferenceChainLog.swift`, `PtsTotalLimit.swift`,
  `StateSyncDebugSettings.swift`, `LaunchSyncTimeline.swift` (the `[LaunchSync]` lines, below).
- The reset and confirm-before-delete: `ResetState.swift`, `FetchChatList.swift`, `StoredMessageConfirmation.swift`,
  `StoredMessageConfirmationDeletionReporters.swift`, `HistoryFillReconciliation.swift` (`FetchedAnswerAge`).
- Holes, fills, view polls: `Holes.swift`, `ManagedMessageHistoryHoles.swift`, `HistoryFillRequestRetry.swift`,
  `AroundHoleFillRange.swift`, `ForumThreadResolutionGuard.swift`, `ForumFillStoreFirst.swift`,
  `PendingMessageReferences.swift` (messages waiting for a late reference), `HistoryViewStateValidation.swift`,
  `AccountViewTracker.swift`; secret chats: `ProcessSecretChatIncoming{Encrypted,Decrypted}Operations.swift`.
- Read state: `SynchronizePeerReadState.swift` (validation and push), `ManagedSynchronizePeerReadStates.swift` (the
  manager), `ReadStateRequestRetry.swift` (the requests' backoff), `ServerReadStateWrite.swift` (writers of the server's
  read state), `PendingThreadReads.swift` (thread reads), `NonMemberChannelReadState.swift` (no read state for a channel
  the account is not a member of; invariant 30); "Read state" below.
- Elsewhere: `Account/AccountIntermediateState.swift` (`AccountMutableState`, `AccountStateMutationOperation`,
  `AccountFinalState`, `AccountReplayedFinalState`, `AccountFinalStateEvents`), `Account/Account.swift`,
  `SyncCore/SyncCore_AuthorizedAccountState.swift` (`AuthorizedAccountState`: the stored pts, qts, date, seq and
  `invalidatedChannels`), `SyncCore/SyncCore_ChannelState.swift`.

`Sources/State/Sync/`:

- `StateOperationQueue.swift` (a value type with no reference to the manager), `DifferenceOutcome.swift`,
  `DifferencePolicy.swift` (also `MainAppPollRead`, the main app's pre-request reads, which both paths share).
- Interpretation: `UpdateInterpreter.swift` + 11 `UpdateInterpreter+<Family>.swift`, `SyncSequencing.swift`,
  `SyncSnapshot.swift`, `SyncDifference.swift`, `SyncChannelRecovery.swift`, `SyncResolve.swift`,
  `ChannelPolling.swift`.
- The replay: `FinalStateReplayer.swift`, `StateReplayPolicy.swift`, `StateReplayVerification.swift`,
  `StateReplayPrepass.swift`, `StateReplay.swift`, `StateReplayBatching.swift`, `StateReplay+StateAdvance.swift`,
  `StateReplay+Finalize.swift`, 11 `StateReplay+<Family>.swift`, `StoreMessage+Updating.swift`.

`Sources/State/Core/` (the core path, below): `SyncCoreHost.swift` (the inbox, effect dispatch, timers, the barrier's
subscribers, teardown), `SyncCoreExecutors.swift` (each effect's executor, an `Impl` extension),
`SyncCoreChannelExecutors.swift` (the channel machine's), `SyncCoreChatListExecutors.swift` (the chat-list machine's),
`SyncCoreHistoryExecutors.swift` (the history machine's), `SyncCoreTopicListExecutors.swift` (the topic lists' machine's),
`SyncCoreReadStateExecutors.swift` (the read state's machine's), `SyncCoreOutboxExecutors.swift` (the outbox's machine's),
`SyncCoreContent.swift` (the boxes behind the core's handles; classification of groups and answers). The Lean side is
`SyncCore/` (`SyncCore/CLAUDE.md`).

`Tests/StateSync/` (in `//submodules/TelegramCore:TelegramCoreTests`, and again on the core path in
`:TelegramCoreTestsLeanSyncCore`, which sets `LEAN_SYNC_CORE=1`):

- Harness: `StateSyncTestCase`, `StateSyncFixture`, `ScriptedServer`, `StateSyncApi`, `UnusedEncryptionProvider`,
  `AccountFinalStateEvents+Testing`; tested by `ScriptedNetworkTests`, `StateSyncFixtureTests`.
- One type or function: `StateOperationQueueTests`, `SequenceSpanTests`, `ReplayRejectionTests`, `ReplayPrepassTests`,
  `ReplayBatchingTests`, `StoreMessageUpdatingTests`, `AccountFinalStateFollowUpTests`,
  `AccountFinalStateEventsUnionTests`, `ChannelRecoveryRequestsTests`, `ChannelResetCoordinatorTests`,
  `AccountStateEventHubTests`, `BranchMergeTests`, `HolesFromPreviousStateTests`, `FinalStateReplayerTests`,
  `NonMemberChannelReplayTests`,
  `StoredMessageConfirmationTests`, `ConfirmationChannelDeletionTests`, `DeliverOnOrderingCharacterizationTests`
  (SwiftSignalKit's `deliverOn` on two bare queues, no manager).
- A real manager end to end: `DifferenceCharacterizationTests`, `NotificationExtensionPollCharacterizationTests`,
  `PushCharacterizationTests`, `PushOrderingPinTests`, `SeqContainerEdgeTests`, `BranchMergePushTests`,
  `EventDeliveryOrderTests`, `StateBarrierCharacterizationTests`, `PollResultLossCharacterizationTests`,
  `ChannelSyncCharacterizationTests`, `ChannelPollSiteTests`, `PinnedForumTopicsPeerTests`, `EditForumTopicTests`,
  `NotificationExtensionPollOutcomeTests`, `PtsTotalLimit*Tests`, `Reset*Tests`, `ArchivedDialogGhostTailTests`,
  `ChatListRecentDeletionTests`, `RecentEditTests`, `ConfirmationDeletionEventTests`, `StoryUpdateEventTests`,
  `WidgetDataUpdateTests`.
- Holes and fills: `ChatListHoleFillTests`, `ChatListForumThreadsTests`, `HistoryFill*Tests`, `ForumHistoryFillTests`,
  `MonoforumHistoryFillTests`, `PreloadFillConfirmationTests`, `ManagedHistoryHoles*Tests`; outside the directory,
  `Tests/AroundHoleFillRangeTests`, `ForumThreadResolutionGuardTests`, `WebpageUpdateEventsTests`.
- The truth server (`TruthServer/`, below): `TruthRequest`, `TruthWorld`, `TruthAnswers`, `TruthSession`; tested by
  `TruthRequestTests`, `TruthWorldTests`; sessions in `TruthSessionTests`.
- The M3 channel rulings on both paths (today's behaviour on the old target, the ruling on the core target):
  `ChannelRulingsTests`.
- The core path's own: `LeanSyncCoreHostTests`, `LeanSyncCoreChannelTests` (skipped unless `LEAN_SYNC_CORE=1`); the bindings from Swift:
  `Tests/SyncCore/LeanAccountCoreTests`, `LeanChannelCoreTests` (the channel machine, and the channel classification),
  `LeanChatListCoreTests`, `LeanHistoryCoreTests`; the core path's chat list: `LeanSyncCoreChatListTests`; its history:
  `LeanSyncCoreHistoryTests`; its topic lists: `LeanSyncCoreTopicListTests`; its read state: `LeanSyncCoreReadStateTests`;
  its outbox: `LeanSyncCoreOutboxTests` (and `OutboxFixesTests`, whose loops with a state manager run there on the core
  target); the M5 history rulings on both paths:
  `HistoryRulingsTests`; M5c's topic-list fixes on both paths: `TopicListFixesTests`.

## Ingress and the operation queue

### The shell

`AccountStateManager` is a public final class; its state lives in the nested `final class Impl`, held in
`QueueLocalObject<Impl>` on `Queue(name: "AccountStateManager")`. Every outer accessor that reaches Impl forwards
through `impl.with` (`queue.async`) or `impl.signalWith` (`runOn(queue)`), so Impl is always entered on its queue;
`synchronouslyIsMessageDeletedInteractively/Remotely` and the confirmation-deletion report use the lock-guarded
`messagesRemovedContext` directly, and `extractIncomingCallUpdate` is static. `Account.swift` builds it twice: in the
`Account` init and in `standaloneStateManager(...)` for the app extensions (the notification service and the share
extension; no call session manager, `shouldKeepOnlinePresence` `.single(false)`). Neither passes `gapWaitTimeout`, so
both wait `AccountStateManager.defaultGapWaitTimeout` (2.0 s); the harness passes `StateSyncFixture.gapWaitTimeout`
(0.05). The outer init registers with `StoredMessageConfirmationDeletionReporters.shared` under `postbox.mediaBox`, so
confirm-before-delete deletions are recorded in `messagesRemovedContext` inside the confirming transaction and reach the
hub's deletion pipe after commit (`notifyConfirmedDeletions`, not the app-side `notifyDeletedMessages`;
`ConfirmationDeletionEventTests`).

### Ingress points

- `reset()` (hops to the queue): the first call creates `UpdateMessageService` and registers it as the network's update
  sink, its pipe feeding `addUpdateGroups`; every call then does `replaceOperations(with: .fetchDifference(...))`,
  `startFirstOperation()` and re-installs the qts acknowledgement. Its only caller in Sources is
  `Account.resetStateManagement()`.
- `addUpdates(_:)` hops and calls `updateService?.addUpdates`: before the first `reset()` the service is nil and the
  updates are dropped (Q8, `testAddUpdatesBeforeResetIsDropped`). An RPC result takes this path. A push from the network
  does not: the engine calls the sink's `networkSessionDidReceive(message:)`, which calls
  `UpdateMessageService.addUpdates` directly, on the thread that delivers the push, without this hop (the pipe's
  subscriber hops in `addUpdateGroups`); before the first `reset()` no sink is registered, so no push reaches the
  manager. `UpdateMessageService.addUpdates` builds groups with `groupUpdates`, `[.reset]` for `updatesTooLong` and
  `[.updatePts(...)]` for `updateShortSentMessage`, which a manager made with `ignoresShortSentMessages` drops (a
  supplementary account's, such as the share extension's, and `standaloneStateManager`'s; master `e6d99316c6`,
  `ShortSentMessageTests`); the sink's `networkSessionDidReset(valid:)` puts `[.reset(valid)]` itself (`valid`, the
  requests the engine says the new session answers, below; `updatesTooLong` puts `.reset(.none)`); each
  goes synchronously onto its `ValuePipe`. Outside tests about 150 lines call `addUpdates`
  (`grep -rn '[sS]tateManager[!?]*\.addUpdates(' submodules --include='*.swift' | grep -v /Tests/ | wc -l`) and about
  20 outside `AccountStateManager.swift` call `addUpdateGroups(` directly
  (`grep -rn 'addUpdateGroups(' submodules --include='*.swift' | grep -v /Tests/ | grep -v AccountStateManager.swift`).
- `addUpdateGroups(_:)`: `operations.absorbUpdateGroups(groups)`, then `startFirstOperation()`; if not absorbed,
  `addOperation(.batchUpdates(groups), position: .last)`.
- `UpdateGroup` (`UpdateGroup.swift`) has eight cases: `withPts`, `withQts`, `withSeq` and `withDate` (what
  `groupUpdates` makes of a pushed container), `reset`, `updatePts`, `updateChannelPts` and `ensurePeerHasLocalState`.
  The direct `addUpdateGroups(` callers (the second grep above) pass `.updatePts` with the pts an RPC result carries
  (`messages.affectedMessages`, `affectedHistory`, `affectedFoundMessages`), or `.updateChannelPts` after
  `channels.deleteMessages`, except two: `applyUpdateMessage` and `applyUpdateGroupMessages`
  (`ApplyUpdateMessage.swift`) pass `.ensurePeerHasLocalState(id:)` for the sent message's chat right after
  `addUpdates(result)`. That case only adds the chat to the snapshot's peers requiring local chat state
  (`SyncSnapshot.swift`), not to the peers it loads (`peerIdsFromUpdateGroups` skips it), so
  `resolveMissingPeerChatInfos` can fetch a missing chat info only when another group of the same batch carries the
  chat; otherwise the batch is discarded (G5).
- `addReplayAsynchronouslyBuiltFinalState(_:)` (view polls): adds `.replayPrebuilt(finalState, completion)` at `.last`;
  the completion puts `true` whatever the replay returned.
- `addCustomOperation(_:)`: adds `.custom` at `.last`. Disposing the returned signal disposes only its forwarding pipe:
  the operation is neither cancelled nor removed. Callers: `SynchronizePeerReadState.swift` (two) and the harness's
  `drainOperationQueue`.
- `pollStateUpdateCompletion()`: `addPollCompletion` joins the first queued `stateBarrier` or adds one at `.last`;
  disposing removes only the subscriber.
- No operation: `standalonePollDifference`, `standaloneReplayAsynchronouslyBuiltFinalState` (the extension's),
  `processIncomingCallUpdate` (hands an `updatePhoneCall` to the call session manager),
  `removePossiblyDeliveredMessages(uniqueIds:)` (merges into `removePossiblyDeliveredMessagesUniqueIds`, which nothing
  shrinks; each replay gets a copy taken on the queue, the coordinator's gets `[:]`) and the hub-only methods
  (`notifyDeletedMessages`, `modify...`, `inject...`, `forceSend...`, `commitSendPendingPaidMessage`, ...).

### Kinds and placement (`Sync/StateOperationQueue.swift`, one test per rule in `StateOperationQueueTests`)

`enum StateOperation` has eight cases: `fetchDifference(Int32, AccountFinalStateEvents)`, `batchUpdates([UpdateGroup])`,
`gapWait`, `processBatch([UpdateGroup])`, `custom(Int32, Signal<Void, NoError>)`,
`stateBarrier(Int32, [MessageId], [(Int32, ([MessageId]) -> Void)])`, `dispatchEvents(Int32, AccountFinalStateEvents)`,
`replayPrebuilt(AccountFinalState, () -> Void)`. An entry is `Entry { isRunning, content }`.

- `startHead()` marks the head running and returns it, or nil when the queue is empty or the head runs. Its only caller
  is `Impl.startFirstOperation()`, the one place an operation starts (`grep -rn 'startHead()' Sources`).
- `add(_:at:)`: `.first` inserts at index 0 and returns true when the queue is empty or the head is not running, else
  inserts at index 1 behind the running head and returns false; `.last` appends and returns whether the queue was empty.
  `Impl.addOperation` asserts `queue.isCurrent()` and starts the head when `add` returns true.
- `absorbUpdateGroups(_:)`: a trailing `batchUpdates` (running or not) takes the groups; a trailing `gapWait` takes and
  drops them (returns true, stores nothing); any other last kind or an empty queue returns false.
- `replace(with:nextId:)` (`replaceOperations`): running entries first, then queued `processBatch`es, the new content,
  ONE `stateBarrier` under a fresh id carrying every queued barrier's ids and subscribers (only if there is one of
  either), the queued `replayPrebuilt`s, `dispatchEvents` and `custom`s. Queued `fetchDifference`, `batchUpdates`
  (groups included) and `gapWait` are dropped. It starts nothing; every caller then calls `startFirstOperation()`.
- `insertEvents(id:events:)` puts a `dispatchEvents` before the first entry that is neither running nor a
  `dispatchEvents` (ahead of queued polls, batches and barriers), or at the end. `Impl.insertDispatchEvents` skips empty
  events (`AccountFinalStateEvents.isEmpty`).
- Barriers: `barrierStepsAside()` removes the head with no kind check when more than one entry is queued;
  `postponeStateBarrier` re-adds it at `.last` under a new id; `addBarrierSubscriber` joins the first barrier;
  `removeBarrierSubscriber` removes the subscriber everywhere; `addIncomingMessageIdsToBarriers` appends a delivery's
  incoming ids and asserts at most one barrier exists.
- Completion: every `pop<Kind>` calls `removeFirst()` and then checks the kind (and the id for `popCustom(id:)`,
  `popDispatchEvents(id:)`; `popStateBarrier(id:)` only asserts it). All but `popFetchDifference()` call
  `assertionFailure()` on a mismatch; the caller then acts on nothing and starts nothing, though the head is gone; the
  exception is `runReplayPrebuilt`, which still calls `completion()` (and `removeFinishedPoll` has zeroed
  `consecutiveResetCount` either way).
- The `operations` accessor (get and set), `addOperation` and `addPollCompletion` `assert(self.queue.isCurrent())`.

Who places what (check with
`grep -n 'addOperation(\|replaceOperations(with:\|insertDispatchEvents(' Sources/State/AccountStateManager*.swift`):
`.first` only for `processBatch` (the `batchUpdates` timer) and `fetchDifference` (slice continuation, reset follow-up);
`.last` for `batchUpdates`, `gapWait`, `custom`, `replayPrebuilt`, `stateBarrier`; any other `fetchDifference` through
`replaceOperations` (`reset()`, the gap-wait timer, `runProcessBatch`'s poll follow-ups, the restart arm);
`dispatchEvents` only through `insertDispatchEvents` (`finishPollCycle`, the restart arm, `runProcessBatch`,
`runReplayPrebuilt`).

### The runners

Six runners invalidate `operationTimer` on entry; `runStateBarrier` only on its `help.test` branch, `runReplayPrebuilt`
never (`grep -n operationTimer Sources/State/AccountStateManager+*.swift`).

- `runFetchDifference(currentEvents:)`: one getDifference attempt; see "The poll path".
- `runBatchUpdates()`: a 0 s `Timer`; when it fires, `popBatchUpdates()` returns every group absorbed meanwhile and
  `addOperation(.processBatch(groups), .first)` runs them.
- `runGapWait()`: a `gapWaitTimeout` `Timer`, then `popGapWait()`, the log line "timeout while waiting for updates",
  `replaceOperations(with: .fetchDifference(...))`. The gap is never re-checked.
- `runProcessBatch(groups:)`: see "The push path".
- `runCustom`: runs the signal; on its end `popCustom(id:)` and the next operation.
- `runDispatchEvents`: `eventHub.dispatch(events, completed:)`; the completion pops, calls
  `eventHub.dispatchAfterNotificationMessages(events)`, sets `appliedQtsPromise` from `events.updatedQts`, adds the
  incoming ids to the barrier and starts the next operation.
- `runStateBarrier`: steps aside to the end while anything else is queued; alone, it sends `help.test` and, on its
  completion or error, pops itself and calls its subscribers if the queue is then empty, else postpones itself again.
- `runReplayPrebuilt`: stores pre-cached resources, replays `.verified`, pops, queues non-empty events, starts the next
  operation, and calls `completion()` whether or not the pop matched.

### `isUpdating` and the poll cycle

`isUpdating` is the signal of a private `ValuePromise<Bool>(true)` (`isUpdatingValue`), which `currentIsUpdatingValue`'s
`didSet` sets only on a change. It becomes true only in `runFetchDifference` and false only in
`Impl.finishPollCycle(events:)` (`grep -rn 'currentIsUpdatingValue = ' Sources`; the property is internal, so the single
false writer is a convention). `finishPollCycle` is called by the final-difference and AUTH_KEY_DUPLICATED arms and by
`channelResetsEnded`. It offers the events to `channelResetCoordinator.endDifferenceChain(events:)`; with no pending
reset context it then does, in order, `insertDispatchEvents(events)`, `currentIsUpdatingValue = false`,
`eventHub.notifySignificantStateUpdateCompleted()`; the caller starts the queue. It never looks at the queue's head.

A poll cycle spans every chain from the first `fetchDifference` until `finishPollCycle` finds no pending context. Slices
and reset follow-ups continue a chain; the restart arm starts a new chain in the same cycle; a pending reset context
takes the events (`endDifferenceChain` returns true) and keeps `isUpdating` true until the coordinator drops it and
calls `cycleEnded` -> `channelResetsEnded`, which calls `finishPollCycle` again and starts the queue when
`startsFirstOperation` is true (after an asynchronous replay; Q12, fixed). `significantStateUpdateCompleted` fires only
there, once per ended cycle. `isUpdating`'s consumers: `AccountTaskManager` starts the managed tasks at the first false;
`ContactSyncManager` (`.waitForUpdatedState`) and `ManagedSynchronizeInstalledStickerPacksOperations.swift` wait for
false; `Account`'s `networkStateSignal` reports `.updating` instead of `.online` while it is true.
`significantStateUpdateCompleted`'s only consumer is `ContactSyncManager`, which refreshes contact presences on it at
most every 2 minutes. The harness pins boundaries through `isUpdating.values`: `[true, false]` for a launch with slices
or a reset, `[true, false, true, false]` for a push followed by a forced or gap-wait poll, `[true]` while a channel
reset is pending.

### Queue semantics the order depends on

`Queue.async` runs inline when `isCurrent()` (a `DispatchSpecificKey` set by `Queue(name:qos:)`), else dispatches;
`deliverOn(queue)` is a `queue.async` per event; `runOn` starts inline when current; `Timer.start` schedules a
`DispatchSource`, so even a 0 s timer fires in a later block. Consequences:

- A slice continuation and a reset follow-up are queued with a direct `addOperation(.fetchDifference, .first)` in the
  block that pops the finished poll, so they start before groups whose ingress block is already waiting on the queue.
- Groups pushed from a callback on the manager queue join the operation queue before the callback returns
  (`UpdateMessageService` -> `addUpdateGroups`, inline); the harness does this with `ScriptedServer.pushInline`.
- Events queued before a `replaceOperations` land behind the new poll, the merged barrier and the queued
  `replayPrebuilt`s, and a later `insertEvents` lands ahead of those: with a barrier or a prebuilt replay queued, a
  forced poll's newer events are delivered before the forcing batch's older ones (Q4-order under Open issues, left by
  the audit's Q4 fix; open; the barrier case pinned by
  `testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued`).

## The core path (Lean sync core, `useLeanSyncCore`)

`AccountStateManager.init(…, useLeanSyncCore: true)` runs the account domain on the Lean sync core's account machine
(`SyncCore/Account/`, spec `docs/superpowers/specs/2026-10-26-lean-sync-core-design.md`, M2a plan
`docs/superpowers/plans/2026-10-27-lean-sync-core-m2a.md`) instead of `StateOperationQueue` and the runners, which stay
empty. The flag is fixed for a manager's life; tests choose it with `LEAN_SYNC_CORE=1`
(`StateSyncFixture.useLeanSyncCore`), and the truth server's `TruthFlipTests` alternate it at every launch over one
Postbox. In the app it is the server's: the app configuration's `ios_lean_sync_core` (`LeanSyncCoreSwitch.swift`:
true, a non-zero number, "1", "true" and "yes" are on, anything else is off, failing closed), in every build. Debug
Settings ▸ "Lean sync core [Restart App]" (`LeanSyncCoreSettings.useLeanSyncCore`) overrides it, in every build too:
Server key (nil, also when nothing is stored), On, Off. The override is the app's, in the account manager's shared data
as the network engine's switch is, so it applies to every account and Clear Database keeps it; the key is each
account's. A store that holds no configuration (after Clear Database; a login, whose record keeps its id) opens on the
key the account's last confirmed configuration had, which the main app records in the account manager too
(`LeanSyncCoreServerKeys`, false as well; a logged-out account's counts until a live one has a key), else on the
newest any account got. A login asks `help.getAppConfig` once before authorization (the server answers it over an
unauthenticated connection; checked on a fresh install) and records the key for the account it becomes
(`recordLoginLeanSyncCoreKey`, `LeanSyncCoreLoginKeyTests`), so a new install's first launch follows the server too.
`storedUseLeanSyncCore` resolves all of it when an account opens (the account manager's part read in the transaction
just before), for every account `accountWithId` builds and for the notification extension's
`standaloneStateManager`, so a change takes effect at the next launch of each, as the Rust engine's kill switch does. The
old path's code is unchanged; both paths share the interpretation, the replay, the event hub and `MainAppPollRead`
(the coordinator is the old path's alone since M3 Task 6).

- **The host** (`SyncCoreHost`, held by `Impl.core`, on the manager's queue; decision 2). `feed(_:)` appends an input
  and, unless already draining, steps the machine once per input in order and performs each effect before the next
  input, so steps never overlap and an input fed during an effect (an inline completion) waits for it. The host holds
  the Impl weakly; completions hold the Impl weakly and hop to the queue in their handler (Q13). Ingress forwards:
  `reset()` → `launched`, `addUpdateGroups` → `pushed` (dropped before the first `reset()`, decision 9),
  `addCustomOperation` → `customAdded`, `pollStateUpdateCompletion` → `barrierAdded`/`barrierRemoved`,
  `addReplayAsynchronouslyBuiltFinalState` → `prebuiltAdded`. The channel machine runs on the same inbox
  (`feedChannel`), with its own tables of what runs, as its tokens are its own (below).
- **The one machine's host** (`SyncCoreHost2`, when `ios_lean_sync_core` is `2`; the one machine's phase B,
  [design](superpowers/specs/2026-11-27-two-way-sync-machine-design.md),
  [plan](superpowers/plans/2026-11-27-one-machine-phase-b-one-step.md)). The same eleven machines run behind one Lean
  step (`SyncCore/One/`): the host posts every input with a tag of its own (`.post x tag`), gives its own inputs
  (`.host`: the launch, the store's reads for the start and the first page, the resets named, a page's commit with its
  channel positions, the refresh machine's environment, the foreground, the network's connection, the outbox's flush,
  its one timer's wake) and runs the inbox (`.run`) until a step returns no `more`, reading the head (`Head`) for what
  it posted; every step takes the clocks (wall, uptime, connected time). What `SyncCoreHost` decides in Swift is Lean
  state and rules there: the inbox and its drain; the start's gate and the inputs kept for it; a chain's pre-scan; the
  first page, ranked with the channels a chain named and judged by the priority machine as it is when its input runs;
  a chain's end and the channel resets it asks; a page's channel positions, observed before its commit; the hold's
  buffers and the release; every machine's timer (the cap and the refresh leases on connected time; one `wake` effect
  tells the host the earliest deadline); the extension's differences (`Config.kind`). What stays Swift:
  `syncCoreRequestChannelPolls`, refs' wants from commits, `readHistory`'s pts as an `updatePts` group, the running
  poll and the covered reset (each needs a machine's boundary to change: phases D, E, G); the history unwant grace,
  the counters' topic confirmations and fill races ("policy", phase D); observation and effect
  bookkeeping; the recorder (the account machine's inputs). Its theorems are `Proofs/One/` (`SyncCore/CLAUDE.md`):
  `one_status_sound` (`chatListCurrent` only when the page is current by the real channels, the page leaving out a
  named channel whose top its commit stored), `one_hold_released` (a
  hold ends within its cap of connected time), and the first world's over the M3 world, which since phase C3 is the
  one world: the queue domains' worlds are its projections, and a finer store (`RStore`, the host's history per chat)
  holds M3's state, channel states and messages at every write but the posts the host keeps (`sw_refines_always`), and
  every message it dates in its chat's history, or in the ids a fill's confirmation found gone before M3 heard
  (`sw_stored_always`, phase C4b.3a; `gone` since C4b.3b-2). G of that history against the one world's server (rule 31,
  `RStore.agreesB`) holds in every reachable one world whose server's message ids lie within the holes' range
  (`sw_history_agrees_always`, phase C4b.3b), for the main history, the M3 moves' writes and, since C4b.3b-2, the
  history machine's fills, links and revalidations (`sw_oneInv_always`); since C4k, with threads and tags (a ghost
  map of each message's spaces, a retag moving a stored message into more), in every space of every account chat and
  channel (`sw_history_agrees_in_always`), and quiescent moves reach a world where every validated view of a live chat
  stores exactly its server's ids of its space (`sw_exact_in_reachable_left`). Differential test 2 compares the reset's history with Postbox's hole index and anchor. Its tests are
  `:TelegramCoreTestsOneMachine`.
- **A session reset the running poll answers starts no second poll** (launch sync time, Part 2; the owner, 2026-11-24:
  "We need to be 100% sure we're not missing a getDifference"). Every request has an id (`NetworkRequestId`, on its
  `WrappedRequestMetadata`, unique in the process), and every session change an engine reads (the server's
  `new_session_created`, a new client session) carries the ids of the requests still pending in it
  (`NetworkSessionResetValidRequests`): sent or not, no answer received, each answered from the new session (accepted
  by it, sent again, or not out yet). The Rust engine
  its `UpdatesReset`'s `pending`; an answer the engine received before the notice is not pending, so its request is
  never listed, whatever order the manager reads the two in. `updatesTooLong` and the Rust engine's lost updates list
  none. The host keeps the main app's running getDifference's id (`runningPoll`, given by `requestDifference(started:)`
  when the request is handed to the network, dropped when its answer or failure is fed), and a pushed reset whose list
  holds it crosses as `.coveredReset` (`syncCoreGroups`), which the account machine sequences as nothing. Any other
  reset polls as before: none listed, a finished poll listed, between slices, during a retry's backoff, the
  extension's. The old path ignores the list and polls after every reset (`LeanSyncCoreSessionResetTests`).
- **The pull syncs are the refresh machine's** (launch sync time, Part 4; `SyncCore/Refresh/`, bindings
  `syncCoreRefreshInitial`/`syncCoreRefreshStep`, types `SyncCoreRefresh…`, the state `RefreshMachine`; Parts 4a and
  4b: fifty entries, `Entry.rule`'s table of period, push-signalled and sends-hash, released in `Entry.all`'s order).
  Every pull sync of `AccountTaskManager`'s first-idle batch leaves it on the core path in the main app: the app
  configuration, terms of service, the app update notice, promo data, contacts' birthdays, global notification settings
  (fetched only when none is stored; the loop still pushes the user's edits), the flagged chat-list groups' stats,
  suggested folders, joined communities, available reactions and message effects, the reaction, emoji-status, emoji and
  sticker lists, the six sticker sets, emoji groups, notification sounds, peer colours, star gifts, saved music, the emoji
  game, AI text styles, the premium promo, auto-download presets, web browser settings, chat themes, the selected cloud
  theme, transcription models and recent inline bots. The old path keeps its loops with today's requests, hashes,
  retries and quirks, built from or sharing the store of the same single passes (`synchronize…Once`, run by
  `syncCoreRefreshPass`). What stays in the batch, and why: community summaries (their `channels.getFullChannel` calls
  follow the joined communities, not a schedule), the group stats' feed, the counters' reindex, the notification
  settings' behaviours and the promo chats' polling. The edit tasks (read states, consume operations, the read-alls,
  pending reactions and star reactions, paid and scheduled messages, peer notification settings, the global settings'
  edit push) and the Outbox's loops left the batch too: on the core path the main app starts them at the account's
  launch (`AccountStateManager.hasLaunched`, true once the first `reset()` launched the core; Parts 4c and 4d), so an
  edit stored before it or made during its catch-up goes out then, and an account the app never launches (a duplicate
  it drops) starts none. The host launches the machine once the main app's account hands
  over the executors' environment (`setRefreshEnvironment`, from `AccountTaskManager.init`: app configuration's
  `confirmed`, which records the server keys, the account manager, whether transcription models and chat themes are
  asked for, the event hub's writers for what is kept in memory; `entries` restricts a test's or the truth server's
  machine to the entries it scripts, since an unscripted request is never answered); a core without it (the
  extension's, a supplementary account's, a test's) runs none. Every entry is background: the machine keeps the hold in
  its own state, fed at every priority hold and release (`.held`), so nothing goes out while any catch-up runs; at most
  four entries in flight within their lease, one per entry (the cap counts entries: global notification settings send
  five requests, the archive stats one per flagged group, the emoji lists their documents' follow-up); a request out
  for 30 s of connected time (`leaseMillis`, Part 4e: the network layer retries a 500 or waits out a flood wait by
  itself, so one can stay open for as long as the server misbehaves) frees its slot without being cancelled or sent
  again, so a stuck request stalls only its own entry, as the old loops' did, and a lease that passes offline is armed
  again, whole, at the connection (the host's `refreshTimerFired`), so a disconnect queues nothing more; due at the
  launch, on its period or
  its executor's schedule (transcription models, the integration guide's), on a session reset (the eight whose change
  rides a pts-less push: attach-menu bots, recent reactions, recent status emoji, notification sounds, the emoji game, AI
  text styles, web browser settings, the cloud theme), on a change push (`updateAttachMenuBots`, `updateSavedRingtones`,
  `updateRecentEmojiStatuses`, `updateRecentReactions`, `updateAiComposeTones`) and on `updateConfig` (app configuration
  and promo data; a hint only: it is best-effort and never guaranteed, owner 2026-11-25, so their periods are what keep
  them current), all read where the host receives them (`syncCoreRefreshTriggers`: every pushed group in
  `SyncCoreHost.pushed`, every getDifference answer's other updates), before the account machine can drop the group (one
  arriving in a gap wait, Q5); a premium change (top reactions), a proxy change (promo data) and a newly flagged
  chat-list group (archive stats) call `refreshDue`. A trigger during a fetch fetches again after it. A request sends the
  stored hash, or the ids hash of the stored ordered list, where it always describes what is stored: the six sticker
  sets send their own cache entry's hash and greeting, premium and all-premium stickers the ids hash on the core path
  (the old path still asks with 0); attach-menu bots (a removed bot keeps the hash), recent inline bots (not modified
  clears the list) and saved music (the list keeps no hash) ask with 0. A transient error retries after
  `Account.retryDelay`; a definite one ends the round (`RefreshOutcome.refused`); on the core path an error writes
  nothing (promo data and suggested folders no longer clear on one, and a group's stats flag stays for the retry).
  Timers keep a wall-clock deadline: one that passed while the app was away fires at the foreground, where the refresh
  machine is held (`resumeHold`) until the priority machine's next release (the resume's catch-up) or the cap passes
  without one, then paced by the cap of four (`LeanSyncCoreRefreshTests`, `RefreshExecutorTests`). One with time left
  runs on to the earlier of its wall-clock and its uptime deadline, so a wall clock set forward when it started and back
  since parks nothing (the owner, 2026-12-01; `testAWallClockSetBackParksNoPeriod`, both hosts).
- **The machine is the whole queue** (decision 3): polls, batches, gap waits, event deliveries (placed by
  `insertEvents`, moved by `replace`, so Q4's order holds), custom operations, the barrier (it probes only when alone,
  Q7) and prebuilt replays, with `StateOperationQueue`'s placement. `isUpdating` follows the machine's `status` effect;
  `idle` also fires `significantStateUpdateCompleted`.
- **What crosses** (decision 7): spans, `updateWebPage`, the groups' sequence fields and dates, the answers' kinds and
  states. Content crosses as handles to immutable boxes (`SyncCoreContent.swift`); a push's groups cross whole as its
  source, so the snapshot sees every group. A difference's message and
  update records cross empty. A state's fields (and the dates and pts that become one) cross as their 32 bits
  (`syncCoreField`/`syncCoreValue`), so a negative one, which the server never sends, comes back unchanged and a guard
  made from it matches the store; spans are clamped (a negative count never applies).
- **Channels are the channel machine's** (M3 Tasks 5 and 6; `SyncCoreChannelExecutors.swift`). The channel machine
  (`SyncCore/Channels/`, bindings `syncCoreChannelInitial`/`syncCoreChannelStep`, types `SyncCoreChannel…`) runs beside
  the account's; the host is the coordinator between them, as `Sync.step` routes them.
  - *Pushes.* `syncCoreChannelGroups` classifies a push's channel part: the updates `UpdateInterpreter+Channels` checks
    against their channel's state (`apiChannelUpdatePtsRange`: new, edit, delete, web page, pinned) with their pts
    spans, one group per channel in push order, the `updateChannelPts` groups' synthetic deletes after them, then each
    `updateChannelTooLong` as its own group. `stored` and `reachable` (an access hash in the store or the push's chats)
    come from a store read after the push (`syncCoreClassifyChannelPush`); a snapshot a commit overtook is caught by the
    guard (rejected, then a poll). The account's groups leave these updates out (`syncCoreIsChannelUpdate`), and its
    batch commit no longer applies `updateChannelPts`. Every other channel update stays the account's content. A push's
    `updateMessageReactions` for a message whose newest applied edit came in the same push is replayed by the channel's
    commit as well, after the edit (`syncCoreReactionsOfEditedMessages`; the commit then forgets the message's counter
    keys, `batchOrder`): the edit's reactions are every member's copy (no chosen order, counts that may not have the
    account's new reaction yet, as in the answer to `messages.sendReaction`), and the account's commit of the reactions
    update may land before it; the old path's single batch applied the edit first (`OwnReactionAnswerTests`).
  - *The batch's polls.* The channels a pushed batch's interpretation would poll inside the batch (its explicit polls,
    `updatePinnedForumTopics` without an order) are handed out (`finalStateWithUpdates(…, channelPolls:)`) and reach
    the channel machine, once the batch is applied, as too-long pushes without a pts; one the push's channel part
    already polls (no stored state) is not asked twice.
  - *Requests* (`readState`, then `send`): getChannelDifference from the stored pts (1 without one; limit 2 in DEBUG,
    100 otherwise) or getPeerDialogs for a reset, sent once. CHANNEL_PRIVATE / CHANNEL_INVALID and a channel without an
    access hash answer `unavailable` (the channel is excluded until it is sighted); every other error is definite and
    the machine retries it with the account's backoff. An answer that excludes the channel (`unavailable`, or a reset's
    getPeerDialogs with no dialog for it) first drops its `invalidatedChannels` record (M4, M3's follow-up 3): the store no
    longer owes it a reset, so the next launch does not ask again; a sighting includes it and polls. Only the records the
    store held when the request went out go, here and at a reset's commit (`owedAtSend`, `syncCoreOwedRecordsSettled`;
    M4's left-open "M2's rest", the owner, 2026-11-03: "Then do the deferred core items"): one a difference wrote
    meanwhile (a newer pts, this launch's marker) stays owed, so a kill before the next reset loses nothing.
  - *Commits* (`commit`): the plan's content applied to a snapshot of its channel (a push's updates through the
    interpreter, a difference or too-long answer through `applyChannelDifference`, a reset through
    `applyPeerDialogs`: the code `pollChannel` and `resetChannels` run), then one transaction: the guard against the
    channel's stored `ChannelState` (pts and `invalidatedPts`; a mismatch is `rejected` with what is stored), the
    `.verified` replay, and for a reset its `invalidatedChannels` record cleared. Its events are delivered at once
    (the channel machine has no delivery queue), so the barrier's incoming ids and its wait cover the account's
    deliveries only. `.unverifiedChannelReset` is never replayed on this path (`LeanSyncCoreChannelTests`).
  - *Resets.* A getDifference's channels (`asyncResetChannels`, always: `ios_disable_parallel_channel_reset_v2` was
    the coordinator's switch and is not read here) are written as owed (`invalidatedChannels`, this launch's marker)
    in the difference's own transaction, and asked for as soon as that slice commits, beside the chain's next slice
    (below). The first launch resets every
    channel the store owes, outside any context (`syncCoreReadOwedChannelResets`), and every poll read the ones
    another process recorded since (another marker: the extension, the old path), each once per core
    (`askOwedChannelResets`). A reset is retried until it commits; a channel named again while its reset runs is
    reset again after it.
  - *The barrier* (`pollStateUpdateCompletion`) waits for the account's work only: a pushed channel post can still
    be committing when it passes (nothing is lost; the work continues).
  - *View polls* (M3 Task 7). `AccountViewTracker.polledChannel` feeds `opened` and `watched` for a channel's first
    view and `unwatched` for its last (`AccountStateManager.channelOpened`/`channelWatched`/`channelUnwatched`) instead
    of `keepPollingChannel`: opening is a sighting (an excluded channel is the account's again) and polls at once;
    the machine then polls the watched channel after each answer's `timeout ?? 30` s, and commits the answer like any
    poll; `addReplayAsynchronouslyBuiltFinalState` is no longer a view poll's. Each answer reaches the
    tracker (`channelPolls(peerId:)`), which marks the channel polled for its timeout (the history's hole decision),
    at the answer rather than after its replay. A view's poll is its own want (`viewWant`, beside `wantPoll`; a poll
    started by it alone is `viewOnly`), polled only while a view watches. The last view's leaving drops the channel's
    timer and that want; a running poll finishes, but a view-only one that fails is not retried, and its pending retry
    sends nothing (M3's follow-up 1; any other reason to poll still polls). Teardown cancels it. The old path keeps
    `keepPollingChannel`.
- **The chat list is the chat-list machine's** (M4; `SyncCoreChatListExecutors.swift`, `SyncCore/ChatList/`, bindings
  `syncCoreChatListInitial`/`syncCoreChatListStep`, types `SyncCoreChatList…`). `ManagedChatListHoles` on the core path
  hands the holes its views show to the host (`AccountStateManager.showChatListHoles`: new ones `wanted`, gone ones
  `unwanted`, keyed by `SyncCoreChatListHoleKey`: the list, the index's date, message id and peer) instead of filling
  them. The machine fills one at a time, the highest first; each page is `fetchChatListAttempt(…, retries: false)` (50 dialogs for the root list's top hole, 100 for every other
  page: `chatListPageLimit`, on both paths since M7a, the owner: "Make it 50 then the rest", "Both paths
  (Recommended)"; the account reset's own page asks the same 50, `chatListFirstPageLimit`: "Yes, make the reset 50
  too")
  (getDialogs, the pinned chats at a list's top, the archive's first page, each sent once); a failure backs off with the
  account's curve and frees the slot for the next hole (D-b); a hole no view shows cancels its request, but a backoff it
  is waiting out stays, so a view that wants it again waits the backoff out instead of asking at once (M4's left-open
  M4; the owner, 2026-11-03: "Then do the deferred core items"; the old path still asks at once); a backoff that ends
  with no view wanting the hole forgets it. The commit is
  one transaction guarded by the account resets committed since the page was sent (`chatListResetEpoch`, counted inside
  each reset's transaction: one in between rebuilt the holes, possibly the archive's or the root's at the same index, so
  the page writes nothing and the hole is wanted again; D-f, the final review's I1), by its hole (`allChatListHoles`
  still has it) and by its age (an answer too old to store writes nothing and the hole is wanted again), then
  `writeFetchedChatListPage`,
  `fetchChatListHole`'s write, without channel states: each channel the page lists goes to the channel machine as a
  too-long push carrying its dialog pts (a poll unless it is past it; never a lowered pts, C7 and D-a gone). The
  pinned chats' sync and a folder's dialogs (its missing chats' `messages.getPeerDialogs`) do the same since phase C4h:
  on the core path they write no channel's state (`setNewChannelStateFromDialogTop` is the old path's), and a channel
  they list without one goes to the channel machine after their write, as a too-long push at its dialog pts
  (`AccountStateManager.channelsListedWithoutState`, `FolderChannelStates`; `HiddenGapTests`'
  `testAPinnedChatsSyncCreatingAnAnchorHolesBelowItsTop`, `testAFoldersMissingChatGetsItsTopAsItsAnchor`). They were
  the last writers of a channel's state outside the channel machine on the core path, so the one world needs no dialogs
  answer that gives a channel its state (O6).
  `dialogsNotModified` crosses as a page without chats and closes the hole under the same guards. The old path keeps `fetchChatListHole` (its fetch is `fetchChatList`, the same
  attempt with retries).
- **Topic lists are the topic lists' machine's** (M5c; `SyncCoreTopicListExecutors.swift`, `SyncCore/TopicList/`,
  bindings `syncCoreTopicListInitial`/`syncCoreTopicListStep`, types `SyncCoreTopicList…`). `managedForumTopicListHoles`
  on the core path hands the holes its views show to the host (`AccountStateManager.showTopicListHoles`: new ones
  `wanted`, gone ones `unwanted`, keyed by `SyncCoreTopicListHoleKey`: the peer and its boundary's date, id and thread)
  instead of filling them. The machine fills one page per peer, at most three at once, the most recently wanted first
  (L-4); each page is `_internal_requestMessageHistoryThreads` (getForumTopics or getSavedDialogs, sent once), read with
  the stored topics inside its span it leaves out (`syncCoreTopicListLeftOut`); those are confirmed by id
  (`getForumTopicsByID`: `forumTopicDeleted`; `getSavedDialogsByID`: a dialog the answer does not hold), sent once, and
  only the ones found deleted are removed (L-6: their records, and a saved dialog's cloud messages, which keep it
  listed, deleted by id); a failure, a stale answer or a failed confirmation backs off with the account's curve and frees the slot; a hole no view shows
  keeps a backoff it is waiting out, so a view that wants it again waits it out, as the chat list's (the owner,
  2026-11-03: "Topic lists too (Recommended)"; the old path still asks at once). The
  commit is one transaction guarded by the account resets since the page was sent (`chatListResetEpoch`), by the peer's
  stored boundary (still the hole's: a channel's topic reset or another writer in between wins) and by its age, then
  `applyLoadMessageHistoryThreadsResultMerging`: messages through D2 and the recent edits, each topic's record merged
  over the stored one (`mergedMessageHistoryThreadData`: read ids never lowered, and the stored unread count kept while
  the stored record has read further, L-5; its read part, `messageHistoryThreadDataKeepingLocalRead`, is every topic
  writer's on both paths since M6), pins, the boundary. A forum page's pts goes to the channel machine as a
  too-long push (L-7). A page that wrote nothing is wanted again while shown. The channel's topic reset stays in the
  replay's transaction and `resolveForumThreads` where it is. The old path keeps its loop (`fillForumTopicListHole`).
- **Read state is the read-state machine's** (M6a; `SyncCoreReadStateExecutors.swift`, `SyncCore/ReadState/`, bindings
  `syncCoreReadStateInitial`/`syncCoreReadStateStep`, types `SyncCoreReadState…`). A slot is a chat or a thread of one
  (`SyncCoreReadStateSlot`: a forum topic, a comment thread, a monoforum's saved dialog). `managedSynchronizePeerReadStates`
  on the core path hands the synchronize-read-state table's operations, each with the chat's local mark, to the host
  (`AccountStateManager.showReadStates`), and `managedThreadReadPushes` the queued thread reads (`pendingThreadReads`,
  pushes only), instead of running them; a new or changed one is fed (`changed` for a push, `validate`). The machine
  runs at most three requests at once, the most recently changed slot first, one per slot; a newer change merges into
  the slot's want (the higher mark; a push makes a validation redundant). Each request is sent once and its error
  classified as the history fills do (`historyFillRequestErrorIsDefinite`): a push is `readHistory` /
  `channels.readHistory` (+ `markDialogUnread`) or `readEncryptedHistory` for a chat (its local read state read at the
  send), `readDiscussion` / `readSavedHistory` for a thread (the machine's mark); a validation is `getHistory(limit 1)`
  then `getPeerDialogs`, and one that finds the server behind the mark becomes a push (it never spins). A transient
  failure backs off with the account's curve and frees the slot; a definite one (and a chat that is not stored, or a
  thread that cannot be named) commits `rejected`, which settles the slot, logged. Every commit is one transaction
  guarded by the store's local mark (the read id, a secret chat's read date; a thread's queued mark): above the plan's
  mark it writes nothing and hands the slot's stored operation back to the machine (a newer local read, or a read
  update since the request, wins). It writes from the host's record of the answer: a push settles the stored operation
  when the local state is still covered by the one pushed (`pushedReadStateCoversLocalMark`, without the old verify
  step's equal count, which a new incoming message breaks without moving the mark); a validation, unless an account
  reset committed since it was sent (`chatListResetEpoch`), stores the server's read state over the stored outgoing
  mark as `validatePeerReadState` does; a thread's commit drops its queued read at or below the mark. App only. The
  old path keeps `SynchronizePeerReadStatesContextImpl` and `ManagedThreadReadPushesContext`.
- **The operation logs are the outbox machine's** (M6b; `SyncCoreOutboxExecutors.swift`, `SyncCore/Outbox/`, bindings
  `syncCoreOutboxInitial`/`syncCoreOutboxStep`, types `SyncCoreOutbox…`, the state `OutboxMachine`). The loops the main
  app starts (`AccountTaskManager`; `Account`'s deletions, viewed stories, peer stories and drafts, `mainApp` /
  `stateManager` only when not `supplementary`: the share extension and Siri keep theirs, A5) take the core path when
  the Lean sync core is on: each registers its own request code (`SyncCoreOutboxRunner`) and feeds its log's entries
  (`syncCoreOutboxLoop`, a window of 100, `AccountStateManager.showOutboxEntries`) instead of running them. The adders
  are unchanged, their in-log coalescing each tag's rule: an entry new in the log is `added` (its slot: the tag and the
  log's peer, and the thread for drafts, A1), a slot whose entries all went other than by the
  host's commits is `removed` (its request cancelled), and a loop that stops has its slots `removed` (the
  `AccountTaskManager` batch starts at the first idle and runs for the account's life; it is not stopped while the
  account updates; on the core path in the main app the batch's fifteen Outbox loops start at the account's launch
  instead, launch sync time Parts 4c and 4d, so a user's edit stored before it or made during its catch-up goes out
  then). The machine (the addendum's table as Lean data) runs one request
  per slot, at most three at once, the oldest want first, the pulls and the app log only when nothing else is queued or
  running; a newer entry of a tag that cancels (pins, installed packs, featured seen, drafts, viewed stories, folders)
  cancels the slot's running request and folds into the new want; pins and drafts wait 2 s, the app
  log 30 s, which the host ends at 50 entries or a `.sync` (`flush`). A `send` reads the slot's stored entries in the
  want's range and hands the runner the newest (drafts, viewed stories), the oldest (the three-way
  merges, whose base it carries; the pulls; the appending tags' one entry), all of them (consumed contents and featured
  packs seen, merged into one request) or, for grouped peers and the app log, the batch from its entry on, as those
  loops batch. Each request is sent once (`SyncCoreOutboxAttempt`, through the `once:` forms of Part 0's retry helpers
  and of `retryRequestIfNotFrozen` for the `.sync` pulls, A3): a transient error ends the send at once and the machine
  asks the entry again after the account's backoff, freeing the slot; a definite one reaches the loop's own handling and
  is the answer unless a later request of the send was taken. The host records each answer (the slot, the entries the
  request carried); the commit removes exactly those in one transaction, logging a definite answer. A loop's local
  writes stay where its request code makes them (the three-way merges write as they go), and drafts' upload wait stays
  in their request, now after the tag's 2 s instead of before a 2 s delay. Secret chats and autosave items are not
  moved. The old path keeps every loop, started at the first idle as before; since Part 4c the five that came later
  in that block (consumed contents, emoji keywords, folders, localization, the app log) start with the others, and a
  folders pull is stored with its `pl` key, which the old path never reads and an older build ignores.
- **History fills are the history machine's** (M5; `SyncCoreHistoryExecutors.swift`, `SyncCore/History/`, bindings
  `syncCoreHistoryInitial`/`syncCoreHistoryStep`, types `SyncCoreHistory…`, closed ranges as `IdRange`).
  `ManagedMessageHistoryHoles` on the core path hands the holes its views show to the host
  (`AccountStateManager.showHistoryHoles`: new entries `wanted` by the view source, gone ones `unwanted` after a 1 s
  grace unless shown again, `SyncCoreHost.historyUnwantGrace`, for every source: a view's holes and a thread context's
  hole flap for a moment while a fill's write rewrites them, and a key nothing wants cancels its fill, H-b, which on
  the simulator sent a thread's `getReplies` four times). Each view entry
  becomes the machine's entry: the peer, the thread, the space with its namespace (interned per session), the direction
  by ids, the count, and its shape (`aroundHoleFillRange` for a direct no-thread everywhere Cloud fill, the sparse around
  rule for a thread, a sub-peer or a custom tag, live locations close everything, and `historyFillReconciles`, read off
  the hole alone).
  The machine runs one fill per (peer, thread, space), pauses an ended entry 20 s, and backs a transient failure off
  with the account's curve. A want stops a lower-ranked source's fill on its key unless it is committing (`preempt`:
  a view's before a thread context's before the preloader's), so a preload or thread fill never holds a view's; the
  stopped fill's want stays and starts again once the key is free. `resetPeerHoles` (`resetPeerHoleManagement`: the
  open path's stale-channel hole) feeds `resetPeer`, which ends the peer's pauses, as the old path's `resetPeer` forgets
  its completed entries, so the hole it adds is asked at once. A new want of the thread opener ends its own entry's
  pause (M5b's M-2): one want per open, withdrawn when its fill ends, so a reopen after a fill that closed nothing asks
  at once, as the old path's opener (never paused) did. Each request is `historyFillRequest` (the request switch
  of `fetchMessageHistoryHole`, extracted) with the machine's bounds, `getHistory`'s rule for every kind (H-e), sent once
  with no `historyFillRequestRetryingTransientErrors`; its error is classified by `historyFillRequestErrorIsDefinite`
  (D4); a request that cannot be built answers `unavailable` (H-a). The answer is parsed as the old path parses it
  (`parseHistoryFillAnswer`) and its `filledRange` computed (`historyFillFilledRange`); on a chat that confirms, the
  candidates are read (`historyFillCandidates`, with their versions) and confirmed (`confirmStoredMessagesOnce`: the old
  path's requests, each sent once; an error crosses as `confirmFailed`, classified as a fill's: a transient one backs the
  fill off, a definite one ends it, and either closes nothing, H-c). The commit
  is guarded by what the host observed itself: the machine's range is a range inside `filledRange`, on a chat that does
  not confirm it starts at or below the answer's lowest message (`syncCoreHistoryClosesFromAnswer`, the model's
  `fromPage`), every candidate inside it was confirmed, and, in the write's own transaction (`historyFillStore`'s
  `writeGuard`), no gap was written over the peer since the request went out (H-d: the account resets,
  `chatListResetEpoch`, and the core path's channel commits that add a hole, `historyGapEpochs`, each counted inside its
  transaction; and no hole added over the range by
  any writer, Postbox's in-memory record of its last hole additions, `Transaction.holeAdded(peerId:namespace:intersecting:since:)`
  against `holeAdditionSequence()` read when the request went out: a missed-id gap from `resolveMissingPeerChatInfos`,
  the open path's `1...max`, the chat-list page's hole and `addHolesEverywhere` included, and an addition over ids
  already in a hole, which leaves the hole tables unchanged, counts too). A page that raced a gap still writes on a
  channel whose fill does not confirm (`syncCoreHistoryStaleCommitAllowed`, the Lean model's `staleCloseOk`, proved
  safe in `history_agrees_always`) when nothing it stores can be a ghost the gap hid: its pts is below the channel's
  `invalidatedPts` (revalidated when shown, the model's "unverified"), or the channel was invalidated since the request
  went out, its `invalidatedPts` risen or its own gap epoch moved (a too-long or reset commit sets `invalidatedPts` to its
  pts, the same value when the resolve that opened an unjoined channel had already set it), so a page at or past it was
  fetched after the gap's snapshot (seen on the simulator: an unjoined channel's first too-long poll answers before the
  open's around fill); and its range
  ends at or below an id that existed when the request went out (the stored top or the page's highest: a message made
  since has a higher id). Live locations never. Otherwise a failed guard writes nothing: a gap in between answers `raced`, which the machine backs off with the account's curve (200 ms first) and asks again, since an
  unjoined channel's first poll answers too long while the open's fill is in flight and the 20 s pause left the opened
  post a skeleton for 21 s (M5's simulator check); a plan the page does not justify answers `guarded`, which pauses the
  entry 20 s; an answer too old to store writes only its confirmation (`stale`); otherwise `historyFillStore`
  (`fetchMessageHistoryHole`'s write, extracted: `storeAndCloseHole`, the follow-ups, the redraws) closes the machine's
  range (`applied`). The old path calls the same extracted pieces with its own bounds. The guard is the one
  `history_agrees_always` rests on (the model's `closeOk`) for every shape the views and the preloader ask: downward to
  1, upward to the top, and around an anchor (the span, `aroundHoleFillRange`'s inferences, the sparse rule), the last
  given the server's `count` and `offset_id_offset` mean what `aroundHoleFillRange` reads them as; live locations
  (`getRecentLocations`) close everything on the server's word alone, outside the theorem, as on the old path.
  Two more sources feed the machine on the core path. `ChatHistoryPreloadManager` gives its first three holes, in its
  own order (sorted again on every update, H-g) and none while offline, as `preload` wants of count 60
  (`AccountStateManager.showPreloadHoles`); the machine runs at most three preload fills, after the views' and threads',
  through the background download session (`network.background()`), which their confirmations and follow-ups use too.
  A slot is freed when its fill ends, fails or its hole is withdrawn (the old path's `isStarted` never was). An open
  thread (`ReplyThreadHistoryContextImpl`) matches its hole by peer and thread (H-f: a thread of another chat with the
  same id is not its own) and hands it over as a `thread` want (`showThreadHole`, by a number per context) instead of
  filling it; one fill per key means it no longer duplicates the view's fill of the same hole, and its hole indices
  follow what the store keeps: it narrows them to the stored thread holes when its hole entry changes and after every
  commit that wrote the thread (`historyThreadCommits`, fired by the commit executor for an applied fill of any source:
  the view's want of the same entry runs it as often as the thread's). The thread's chat view takes its holes from
  those indices, not from the store; read only on an entry change, they kept a filled hole in the view, whose entry
  then never changed, and the machine asked it again after every 20 s pause while the thread stayed open (F-2, M5b's
  simulator check; `LeanSyncCoreThreadHoleTests`). The thread opener's own anchored fill (`_internal_fetchChannelReplyThreadMessage`, H-h)
  is the machine's too (M5b's decision 2): an `opener` want, ranked first, keyed as the thread's (so it stops a thread
  context's fill on the key, T-5), handed over by `AccountStateManager.fillOpenerHole` and awaited until its commit
  (`applied`, or `guarded` with nothing closed) or its definite end; a raced or stale commit is asked again. The commit
  closes what the page justifies, guarded (T-3), so the opener closes nothing itself. It goes beside
  `getDiscussionMessage` when the group and thread are known locally (`replyThreadCorePlan`, I-4: a fill of that thread,
  kept only if the answer names it), else after it (`.sequential`). `getDiscussionMessage`'s transient errors are asked again after a backoff and
  whose definite ones end the open (T-4, `replyThreadCoreDiscussionMessage`). The server reported comments, so the
  entry is `occupied` (T-2): an empty page closes nothing (`closedBy`; a sparse around page still closes the whole range, which it proves exhausted;
  `LeanSyncCoreOpenerTests`). The opener's cache check (`replyThreadCachedWindow`) reads the thread in a transaction
  (`getMessagesHistoryViewState`), which tracks no holes: a tracked read showed its hole to the holes view for an
  instant, and the host, keeping a view's hole wanted for the unwant grace, sent a 100-message fill beside the opener's
  (`testTheOpenersCacheCheckSendsNothing`; Postbox's `TransactionHistoryViewStateHolesTests`).
  The shared-media list's fill (`SparseMessageList.loadHole`, M5b's decision 4) is the machine's as well: a `sparse`
  want on the tag's key, after the views', awaited as the opener's (`fillSparseHole`), so it takes getHistory's bounds
  (H-e), the guarded commit and one fill per key (S-4). A fill that ends for good frees `loadingHole` (S-2), and one that
  closed nothing (`guarded`) keeps the placeholders, asked again at the next `loadHole` (S-3;
  `LeanSyncCoreSparseTests`). The skeleton's and the calendar's requests write no holes and stay where they are. A
  calendar page's messages are stored as a fill's answer (D2, the recent edits, `FetchedAnswerAge`); a page whose answer
  is too old to store is asked again after `FetchedAnswerAge.staleRestartDelay`, since its days are read from what was
  stored (M5b's M-6, both paths: it was taken with its days blank until the next load).
  For the tests, `AccountStateManager.historyFillEnded(entry)` completes when a fill of `entry` ends (its commit, applied,
  stale or guarded, or a definite failure or `unavailable`): the truth sessions fill through the machine with it
  (`TruthSession.historyFill`).
- **Catch-ups and priorities are the priority machine's** (M7a; `SyncCore/Priority/`, bindings
  `syncCorePriorityInitial`/`syncCorePriorityStep`, types `SyncCorePriority…`, the state `PriorityMachine`; the plan
  `docs/superpowers/plans/2026-11-02-lean-sync-core-m7.md`, with the owner's rulings: no foreground poll, the 10 s cap,
  the title clearing at `chatListCurrent`). Every poll the account machine starts (its `readPollInputs`: launch,
  `updatesTooLong`, a gap, a new session) is a catch-up: the host steps the machine with `chainStarted` before it
  performs the account step's effects, and with the step's `idle` likewise, in the effects' order (the `catchingUp`
  status comes before the poll's read, and whatever reacts to it finds the hold on; a step that ends one cycle and starts
  the next has `idle` first); a difference slice and the poll after an account reset read again inside the chain
  (`inChain`, until `endChain`) and start no new catch-up, so the cap counts from the chain's start and reads the first page (`syncCorePriorityReadFirstPage`: the root list's top 20 entries as stored, a chat whose peer the
  store lacks included (`Transaction.getTopChatListIndices`; before, such a chat left the page and any hole counted as
  above it, so that catch-up ended only at the cap), their channels, and whether a chat-list hole lies above the 20th, into which the host ranks every channel the current
  catch-up's differences named too long by the top each update carried (below, `chainNamedChannels`, cleared when the
  next catch-up starts); read at a chain's start only
  until it was first read, the launch's), also after every applied
  root chat-list page, after the account reset, and at the chain's end, whose `chainEnded` it feeds only once that read is back (dropped if a newer chain
  started meanwhile, `chainGeneration`), so the chain's commit is judged by the page its differences left. The app's
  host holds from its first launch (`launch`, before the launch's chain begins) until the machine's first release; a
  core that is never launched (a supplementary account's, or one the app drops as a duplicate) holds nothing else (the
  owner: "Agree with your guard"); before the main app's first launch the host keeps what the hold keeps (an outbox
  pull or an entry of a tag held whole, a read-state validation: `backgroundHeld`, launch sync time Parts 4c and 4d),
  so in a core never launched they stay withheld. The machine holds the
  `background` class from the chain's start until the first page is current (`chatListCurrent`: the chain's end,
  `endChain`, has passed, the page was read with no hole above it, and none of its channels has work in the channel
  machine: a request, read, retry or commit running, a reset or poll wanted, pushes held; `syncCoreChannelsPending`,
  read after every channel step and before the chain's end is fed, so the end is judged with the resets its slices
  started),
  or until its cap's timer fires 10 s after the chain that began the hold (a chain starting while it holds keeps the
  timer); the account's `idle` releases too. While `background` is held the host keeps, and gives at the release as it
  stands then (one withdrawn meanwhile is not given): history `wanted` of the preload source (`withheldHistory`, by
  source and entry: another source's unwant of the same entry is forwarded; an open chat's revalidation is visible,
  the owner: "Open chat is visible (Recommended)", and every revalidation batch comes from an open channel view),
  read-state validations (`withheldReadStates`), outbox entries the hold keeps (`withheldOutbox`, with their kind,
  given back while their log index is still shown, a negative one included: `syncCoreOutboxStillShown`): by one Lean
  rule, `Priority.outboxEntryHeld tag pull` (launch sync time, Part 4c), a pull (its loop's runner reads the kind from
  the entry's contents, `SyncCoreOutboxRunner.isPull`: the saved and recent lists' `.sync`, a folders sync stored as a
  pull under its `pl` key) or any entry of a tag held whole (the background tags; the installed sticker tags, whose entry
  does not say and whose runner waits out the catch-up anyway), never an edit of another tag (`edits_not_held`), so a
  pin, a draft, a deletion or a folder edit goes out during a catch-up; before the main app's first launch the hold
  counts as on for these, and the inputs kept until the other machines start go through it, and the `readState` that starts a reset of a channel off the first page
  (`heldChannelEffects`, `syncCoreResetRead`; it starts at once when the channel comes onto the page). **A channel the
  catch-up names too long is ranked by its server top** (the owner, 2026-11-03: "use the new updateChannelTooLong with
  the additional fields"): the difference commit hands the host each `updateChannelTooLong`'s `last_msg_id` and
  `last_msg_date` (flags.1, `syncCoreChannelTooLongTops`), kept in memory for the catch-up (the message is not stored
  before the reset, so nothing is written); the first page is the top 20 of the store's first page merged with the
  named channels placed by those tops (a stored one by the later of its index and its top, so a pinned chat keeps its
  place; `syncCoreRankedFirstPage`). A named channel on that page has its reset not held and `chatListCurrent` waits for
  it; one below it is background, as an owed reset. One whose update carries no top (an older server) counts as on the
  page, as M7a's stopgap had every named channel (the owner, 2026-11-02: "For now we should play it safe"). Since layer
  238 the update can carry the message itself (`last_message`, flags.2; the owner, 2026-12-08: "defer
  getChannelDifference for these updates until after "Updating" status passes"): the main app's difference commit
  stores it as the dialog's top (`ChannelTooLongTopPolicy.storeCarriedMessage` in `finalStateWithChannelRecovery`:
  `.UpperHistoryBlock`, so Postbox holes the history below it, through the records of recent deletions and of edits
  since the difference's request went out, again in the commit's transaction (`finalStateRecheckingCarriedTops`: a
  channel commit may delete or edit it while the resolve stages wait; none from an answer too old to store,
  `FetchedAnswerAge`, whose channels then wait as ones whose updates carry none), with no pts, anchor or hole from the previous state, and the channel's
  `invalidatedChannels` record written as before), its peers loaded with the difference's but not required (a post
  naming a peer neither stored nor in the difference is not stored, `applyChannelTooLong`, and its channel waits as
  one whose update carries none: a required one would have the replay refused, `ReplayRejection.verify`, and polled
  again at once to the same refusal), and the top the host is handed says so (`AccountFinalState.storedChannelTops`,
  `SyncCoreChannelTop.stored`, the one machine's `ChannelTop.stored`): the channel ranks, pushing the others down, but
  is none of the page's channels, so `chatListCurrent` (the title) does not wait for its reset, which waits for the
  release like an off-page one's. Until the reset the dialog's unread count is the store's (the stored post counted
  in it) and its counters stay unconfirmed, as after any `updateChannelTooLong`. No read state comes with the post, so
  the difference's events leave it out (`ReplayPrepass`): the channel's next applied difference, too-long or reset
  commit notifies it when it stores it again at the top or in order (`.UpperHistoryBlock`, `.InOrder`, the stores a
  prepass notifies), against the read state that commit brings, and otherwise drops it when it stores a newer message
  of the channel so (notified as the commit's own, as before layer 238) or is the reset; an excluded channel drops it
  too (`AccountStateManager.Impl.deferredCarriedTopNotifications`, `syncCoreTakeDeferredCarriedTopNotification`; in
  memory, so a kill before that commit loses the notification). A carried post deleted before the deferred reset
  stays above the reset's top until the channel is opened and its validation removes it, as after a too-long answer. The flag lives with the chain's named
  channels: a chain that starts before the reset ran clears it, and its page waits for that reset. The old path keeps
  layer 234's raise and the extension's core stores nothing (`.raiseChatListMinTimestamp`, `.none`); a pushed update is
  the channel machine's, which polls at once and stores no carried message. Only resets
  owed from earlier launches (or another process) and named channels off the page or with their top stored stay
  background. A request
  already running runs on; a background want a machine had taken before the hold began starts when a slot frees (only
  new wants are held). The channel machine's context waits for every reset, so `idle` (and `isUpdating`,
  `AccountTaskManager`, `significantStateUpdateCompleted`) comes after all of them, as before; held resets count as
  channel work for `channelWorkSettled`. The machine's `status` (`catchingUp`, `chatListCurrent`, `idle`) drives
  `AccountStateManager.isUpdatingChatList` (`isUpdating` and still catching up), which `Account.networkState`'s
  "Updating…" title follows on the core path; every other `isUpdating` consumer still waits for `idle`. On the core
  path `ChatHistoryPreloadManager` shows its holes whenever the app is connected (`coreShowsHoles`: `online` or
  `updating`), so the hold, not the end of updating, keeps them during a catch-up and a running preload fill is no
  longer withdrawn when a chain starts; the old path still waits for `online`. The extension's core runs an inert
  one. The cap's timer starts at the account's first connection after the hold began (launch sync time, Part 3:
  `SyncCoreHost.networkConnectedChanged`, fed from `Network.connectionStatus`, `updating` or `online`), not at the
  chain's start: offline (no network at launch, or a second account the wakeup manager keeps disconnected in the
  foreground) nothing the hold keeps could go, and a release would only queue it behind the poll. The tests shorten the
  cap (`SyncCoreHost.priorityCapMillis`; `LeanSyncCorePriorityTests`, `testTheCapWaitsForTheConnection`). The launch
  lead: an authorized main-app account's network tells its main session to send the account's first sync request of
  the process alone (`request(…, asLaunchLead: true)` taking the network's `launchLeadAvailable`, marked by
  `requestDifference` on both paths, by a first launch's batch,
  all four, and by the old path's fresh-login `getState`); the gate is the Rust engine's
  (`submodules/MTProtoRustEngine/CLAUDE.md`), so on that connection nothing else goes before the first answer
  (`LaunchLeadMarkingTests`). Catch-ups are
  measured in round trips, not seconds (the owner: "Sequential dependencies add, parallel dependencies max()"): the
  truth timeline's server answers in rounds released when the app is quiet and its store settled, and a milestone's
  depth is the rounds released by then (`docs/superpowers/plans/2026-11-02-lean-sync-core-m7.md`, "The timeline's
  metric"). Logs: `SyncCoreHost: a catch-up holds background work`, `background work
  released[ by the 10 s cap]`, `priority status …`, `channel …'s reset waits for the first page`.
- **Commits store first; references are follow-ups** (M7b; `SyncCore/Refs/`, bindings `syncCoreRefsInitial`/
  `syncCoreRefsStep`, types `SyncCoreRefs…`, the state `RefsMachine`; `Sources/State/Core/SyncCoreRefs.swift`; the
  plan's "M7b addendum", approved 2026-11-03). The app's batch, difference, channel and chat-list commits, the account
  reset and the history fills store their messages without resolving what they reference (`SyncReferencePolicy
  .storeFirst`: `finalStateWithChannelRecovery` runs only the thread-info stage, for a topic not stored, and the
  chat-info stage, needed for listing: the two exceptions, A2; `applyChannelDifference`, `applyPeerDialogs`,
  `fetchChatListAttempt(resolvesEmoji: false)`, `_internal_resetAccountState(registerReferences:)`,
  `withResolvedAssociatedMessagesOrStoringFirst`, `historyFillStore(registerReferences:)`). In the replay's own
  transaction `syncCoreRegisterReferences` writes what the stored messages reference and the store lacks (reply
  targets, other referenced messages, stories, custom emoji files) to `PreferencesKeys.pendingSyncReferences` (A4: a
  kill after the commit loses nothing) and registers the sources whose reply target or story is missing in
  `PendingMessageReferences` (the bubbles draw a skeleton; `AccountStateManager.setPendingMessageReferences`, from
  `Account`). A follow-up is visible when its chat is on screen or the source is a first-page chat's top message (A5,
  the owner: "Show generic text briefly": `chatListCurrent` does not wait for them); a topic retry
  (`pendingForumThreadInfos`) is visible too and the machine fetches it (A8: `managedForumThreadInfoRetries` runs on
  the old path only). The host watches both entries (`syncCoreWatchRefs`, and reads them again on the foreground for
  what the extension left, `syncCoreRereadRefs`) and feeds a want per key (a chat and a kind) at a generation; the
  machine sends at most three requests at once, visible keys first and the oldest first within a class (the owner:
  "Visible first (Recommended)"), backs off a transient error with the account's curve, ends a generation on a
  definite answer, logged, and holds refs-class wants as `background` during a catch-up (`withheldRefs`). Its commit
  (`syncCoreRefsCommit`) is one transaction: an answer older than the record of recent deletions keeps one writes
  nothing (`tooOld`, asked again); otherwise a found target is written only where the store holds none and the app did
  not delete it lately (A9, the filters of `fetchedMessagesWithoutRecentDeletions` and
  `fetchedMessagesWithRecentEdits`; a target of an unknown topic with that topic's info from the answer), the settled
  items leave their entry, their skeletons are released and their sources redrawn (`storeMessageRewritingCurrent`).
  A story is written otherwise: the newest request's answer wins (the truth server's stories, core seed 13; owner,
  2026-11-05: "Newest request wins (Recommended)", both paths). Its request takes the old path's story lease
  (`StoryResolutionLease`, `StoryRefreshContext`) and is ordered among every request for the story when it is sent
  (`StoryRefreshContext.sent`, each retry again); its answer, live or missing, is written where the lease takes it (the
  story unchanged since the send but by older requests' answers), while a newer request's answer or another writer (a
  push) keeps its copy. Before, anything stored was kept, so a copy from an older answer outlived a newer "missing".
  The old path's resolver orders its leases the same way, from the send, not the lease's start: a retry begun first
  and sent last was dropped by the older answer of a request sent between (old seed 60); a retry such an answer
  dropped is listed again with the story as that answer left it.
  A story found missing (an answer without it, the core's refs commit, the old resolver, a difference's inline deleted
  story in the replay's prepass) leaves its peer's active list too (`_internal_dropStoryFromActiveList`; core 175;
  owner, 2026-11-05: "Drop from list (Recommended)", both paths): `setStoryItems` writes every listed story's entry, so
  a later rewrite of the list (a push of another of the peer's stories) brought the stale item back. The drop rebuilds
  the remaining entries from each story's stored entry (the list's copy only where none is stored; a sibling stored
  missing leaves the list too), since `setStoryItems` would otherwise write a sibling's older list copy over a newer
  entry (the main session's review of a640b24538).
  A target a follow-up stores registers nothing it references in turn: one level, as on the old path (owner,
  2026-11-03: "One level (Recommended)"; before, each stored target registered its own reply target and reply
  chains were walked one round trip a link); a target shown later in its chat registers its references through that
  chat's history fill. The pinned chats' sync (outside the core's
  commits) registers its top messages' references through `AccountStateManager.registerStoredReferences` (core path;
  on the old path it resolves them inline before its write, `withResolvedAssociatedMessagesOrStoringFirst`, as its other
  pages do, asking a transient error again: before, it never asked for them; owner, 2026-11-03: "Fix old path too
  (Recommended)"). A key whose peer the store cannot name
  now is asked again after the backoff, nothing sent meanwhile (as the pending topics' retry keeps one).
  The extension's core resolves inline with the thread-info stage once (`.inlineOnce`: C10 gone on the core path, A7)
  and writes what it leaves to the same entry (A6). The old path is unchanged (`.inline`). `SyncCoreHost.storesFirst`
  (the truth timeline's "before" measure) turns the app's back to resolving first. `LeanSyncCoreRefsTests`.
- **The unread counters' machine** (unread counters plan 3; `SyncCore/Counters/`, bindings `syncCoreCountersInitial`/
  `syncCoreCountersStep`, types `SyncCoreCounters…`, the state `CountersMachine`; `Sources/State/Core/
  SyncCoreCounterExecutors.swift`): the app's only. `SyncCoreHost.showMessageCounters(context:keys:)` feeds every
  context's keys on screen, joined (`visible`), and each shown key's confirmed bit as a `messageCounterStats` view
  changes it (`stats`); `fillMessageCounter(key:range:completion:)` feeds a jump (`jump`), its completion run once a
  fill of the key ends. The fill asks the key's lowest hole as it is at the send, as the old path does, not the jump's
  range: a reset since the jump can have grown the hole, and a fill of part of it takes the server's count, which a push
  in flight on an id the index knows then counts again (unread counters plan 4, Task 8). The machine asks keys coming on screen together once none came for 0.3 s (at most 1 s after
  the first), a shown unconfirmed key again after 1, 2, 4, 8, 16, then 30 s, at most three requests at once (fills, then
  read-alls, then confirmations, a forum's topics before chats); its requests run the shared executors
  (`MessageCounterExecutors.swift`) sent once, a transient failure backing off with the account's curve. A commit names
  the keys to ask again (raced, or left unconfirmed by a pending read) and the ones a definite error ended within the
  executor's halving (they wait until they leave the screen). Two orders are the host's, not the machine's (the network
  may answer any request that late, so the machine's guarantees hold): a raced fill goes out again after
  `messageCounterRaceBackoff` of the key's fills that raced in a row (`counterFillRaces`), and a chat confirmation waits
  while a topic confirmation of one of its peers runs, until that one's commit, failure or cancel
  (`counterTopicConfirms`, `heldCounterConfirms`), since the machine starts both at once when two slots are free. Its in-flight requests and timers keep the host
  unsettled (`checkChannelSettled`); a teardown runs the waiting jumps. The read-alls are its too, not the outbox's
  (Task 10): the loops' core branch (`managedSynchronizeMarkAllUnseen…Operations`) feeds the read-alls each log holds,
  one per chat or thread, with the version its read left on the key (`showStoredReadAlls`, `readAll`), and the machine
  sends a key's once its running one ended (a newer one stored meanwhile goes after it; nothing is cancelled). The
  request covers the read-all the log holds when it goes out, which the host records for the commit
  (`requestMessageCounterReadAll`); an answer moves its pts (a channel's to the channel), commits `more` while the
  server has more to read (`offset` not 0, sent again) and otherwise removes the covered read-all from the log and
  confirms the key if its version is unchanged, unless a newer read-all of the key is stored, whose own acknowledgement
  confirms it (this one's touch would move the version that one carries) and which the host feeds again so it is sent
  in its turn (`endMessageCounterReadAll`, `counterReadAllEnded`). A definite answer removes it unconfirmed.
  `LeanSyncCoreCountersTests`.
- **A poll reads before it asks** (decision 4): `readPollInputs` is `MainAppPollRead` in one transaction; its
  invalidated channels are the channel machine's (above). The limit rides in the request, so retries resend it.
- **The core owns retries** (decision 8): `send` issues getDifference (`requestDifference`, `.mainApp`) or the first
  launch's batch once, with no `retryRequest`; every getDifference `MTRpcError` crosses as a definite error.
  AUTH_KEY_DUPLICATED (406) ends the cycle; anything else is retried after `min(5000, 200 · n)` ms. The batch's
  failures cross as transient ones and are retried alike.
- **Commits** (decisions 5 and 6). A batch: `initialStateWithUpdateGroups` over the pushed groups without the channel
  machine's updates and `updateChannelPts` groups (M4, M3's follow-up 2: a peer only a channel update names no longer
  rejects the account's part with `missingPeers`, and the channel commit's own snapshot asks its explicit polls), the
  plan's guard
  against the snapshot's state (a mismatch is `rejected` with the stored state: another writer moved it, a poll
  follows), the plan's merges, its state written once, `finalStateWithUpdates` with the plan's updates
  (`shouldPoll`/`missingUpdates` false: the machine decides the follow-up), then the replay
  (`.verified`). The executor reports `AccountFinalState.shouldPoll` as `forcesPoll` and `discard` as `discarded`. A
  difference: `applyDifferenceAnswer`'s steps with the found states on a rejection. A rejection
  reads the stored state in the replay's own transaction. A plan an executor cannot run (a difference plan without its
  request's state or its answer: the machine makes none) is answered
  `rejected` with no state found, so the poll asks again rather than waiting for an answer that never comes. DEBUG builds
  assert after every applied commit that the stored state is the one the machine planned (the runtime audit).
- **A first launch is one batch, then an account reset's write** (M8a, M8b). Without an inner state the poll sends
  the request `firstPage 50 32` (`syncCoreSendFirstLaunchBatch`): `Network.requestFirstLaunchBatch`, updates.getState
  and the root list's and the archive's top pages (`messages.getDialogs` from the top, the root's with its pinned
  chats and `folder_id` 0 as every main-list page, 50 and 32), each page sent with `invokeAfterMsg` to the state, so
  the server computes both after it: one round trip. The account's folders (`messages.getDialogFilters`, the owner:
  "First load the folder tabs in that batch") go out in the same turn, unchained: they carry no pts, so how often they
  went out does not matter and their error is no folders. The commit stores them in its transaction as the folders'
  sync stores an answer into a store that never synced them (`storeFirstLaunchFolders`; a store with folders of its own
  or synced ones is left to that sync), so the folder tabs show with the page; the folders' sync still runs later and
  resolves the peers they name (`testAFirstLaunchStoresTheBatchsFolders`). The page shows at its write: the server
  answers fewer than 50 (46 on Simulator A), so the hole below the page lies inside the chat list screen's 50-entry window, and
  a window at the top of the list shows its chats above its highest hole (`EngineChatList`,
  `ChatListShortFirstPageTests`; before, such a window showed only the archive row until the next page filled that
  hole, a second round trip). The batch is used only when each page's answer came from a send whose `invokeAfterMsg`
  named the getState send whose answer is the state (E-1; a whole batch sent again after a transport restart, each page
  chained to the state's new send, is used), however often each went out (`NetworkFirstLaunchBatch.answered`);
  otherwise (`.repeatNeeded`, logged with each answer's send and chain), and on getState's or the root page's error, the
  core gets a transient failure and sends the whole batch again after the backoff. The archive's error is an empty
  archive page. The host builds the page from the two answers (`fetchedFirstLaunchPage`: the root's pinned chats are
  its dialogs flagged pinned, in the answer's order, no getPinnedDialogs; every chat of the archive's page is the
  archive's), holds it by the batch's token (`SyncCoreHost.firstLaunchPages`, dropped once committed, when the next
  batch is sent and at teardown) and gives the core the state (`Answer.firstPage`). Its effect `firstLaunchCommit`
  (`syncCoreFirstLaunchCommit`) is `_internal_resetAccountState(…, installing:, prefetched:)`: no request of its own,
  one transaction that installs the batch's whole state (pts, qts, date, seq) with the page, its channels' states
  included. A forum topic of the page's messages that is neither stored nor carried in full is a follow-up registered
  in that transaction (`pendingForumThreadInfos`; no getForumTopicsByID before the write), custom emoji too. It writes
  nothing unless the record is still there with no inner state (another writer, or none), nor when the answers are
  too old to store (`FetchedAnswerAge`, measured from before the batch went out); `resetDone` then reads what is
  stored, and the machine sends the batch again after the backoff (`min(5000, 200 · n)` ms) when there is still none.
  With a state stored, the chain goes on with a getDifference from it, as after a reset. A push meanwhile waits behind
  the commit. The extension never sends the batch (no stored state ends its poll) and never runs this reset. The
  `differenceTooLong` reset, the other way round, writes nothing into a record without an inner state
  (`requiresInnerState`): a page without a state is no store to continue from. `LeanSyncCoreHostTests`:
  `testAFirstLaunchSendsOneBatch`, `testPinsComeFromTheRootAnswer`, `testAPageChainedToAnEarlierSendOfTheStateIsNotWritten`,
  `testABatchSentAgainWholeIsWritten`, `testAnUnchainedPageIsNotWritten`, `testAnArchiveErrorWritesAnEmptyArchivePage`,
  `testAForumTopicIsAFollowUp`,
  `testAStaleBatchIsSentAgain`. On the truth timeline a fresh login's page is stored after one round trip (`pageRT` 1, after
  the batch's three requests; M8a's was 2: getState, then the reset's requests), which `testCatchUpTimeline` checks on the
  core path. The proofs: `first_page_one_round_trip`, `batch_answer_commits` (`SyncCore/CLAUDE.md`).
- **The other machines start at the first state** (M8a, as the model's world does: `cl_silent_before_state` and the
  other domains' likewise). Until the host learns of a stored state, only the account machine and the priority machine
  run (`SyncCoreHost.othersStarted`). The host learns of one at the poll's read finding one (`syncCoreReadPollInputs`,
  so an install with a state starts them at its launch, as before), at a reset's result with one (a first launch's
  write, or a state another writer stored meanwhile), or at the read the first input kept for them asks
  (`syncCoreReadStoredStateForStart`): a core that is never launched (a supplementary account's) reads no poll inputs,
  and a view may want something before the launch (`testANeverLaunchedCoreHoldsNothing`). Until then every input for the channel, chat-list, topic-list,
  history, read-state, outbox and follow-up machines waits in `beforeStart`, in the order it came: a view's want, a
  watch, a user's outbox change and an owed reset are kept, never dropped. `startOthers()` gives them to their machines
  before the reset's `resetDone` and the channels its write moved, but for a chat-list want of a hole the write removed
  (it rebuilt the chat list; the view wants its new holes as it shows them, and the model's machine starts with no
  want: `testAKeptWantOfAHoleTheWriteRemovedIsNotSent`). A channel push before then is dropped, as a push
  before a launch is. The getDifference after the first state names the channels that moved, and a channel left
  behind is polled when opened. So a first launch sends nothing but its batch before its commit
  (`LeanSyncCoreHostTests`: `testNothingButTheAccountSendsBeforeTheFirstState`,
  `testTheShownHoleIsFilledOnceTheOthersStart`, `testAnOutboxChangeBeforeTheFirstStateIsSentAfterIt`). The
  extension's core starts with them: it never installs a state.
- **Chain ends and channel resets** (decision 6; M3 Task 6, its chain-end rule superseded on 2026-11-02 by the owner:
  "Start after first slice"): a difference slice's commit hands the channels it named to the channel machine at once
  (`askChannelResets` → `resetAsked … true`, before the slice's `committed`), so their resets run beside the chain's
  next slice, as on the old path. At a chain's end the machine emits `endChain`; the host answers `chainEnded taken`,
  taken while the channel machine's context still waits for a reset the chain's slices started
  (`syncCoreChannelContextPending`). A taken chain stays `catchingUp` until the channel machine settles the context
  (`resetsSettled` → `channelResetsEnded`), but its events go out at its end, before anything behind the poll starts:
  the channel machine's context carries none of them (each reset delivers its own events as it commits), so a taken
  end that left them to it lost them, and a catch-up that named a channel too long notified none of its new messages
  (fixed 2026-12-08 with layer 238, whose deferred reset made it the rule: `EventDeliveryOrderTests`
  `testADifferenceThatNamesAChannelTooLongNotifiesItsMessages`). The old path still delivers them with the
  coordinator's context, at the cycle's end. The context can settle before the answer: the chain's events are then
  queued with it, as `finishPollCycle` does. A context that settles before the chain ends
  (every reset committed, or every named channel excluded) is ignored by the account, and the chain ends on its own;
  so `catchingUp` still ends only once every reset the chain started has committed. A later chain that names no
  channel ends its cycle on its own, whatever an earlier context still waits for.
- **The reset**: `waitBeforeReset n` waits `consecutiveResetDelay(n)` (none for the first), then `resetAccount pts` runs
  `_internal_resetAccountState`; both are held in `accountResetDisposable`, disposed only in `deinit`. The stored state
  read after the reset is the machine's new projection. On this path the reset never lowers a stored pts another
  writer (the extension) moved past the reply's while it ran (`keepsHigherStoredPts`, D-e; the old path writes the
  reply's), nor a channel's pts above its dialog's (the channel machine committed past it), and each channel whose pts
  its page moved is fed to the channel machine as `storeChanged` after the
  commit (`wroteChannels`, as the model's world does), which polls it from there. The Lean model's reset write follows
  this path's (`Store.accountResetWrite`, `ChannelStore.resetDialogs`; differential test 2's over-store case, phase
  C2); the old path's differs (the reply's pts installed, the ghost tail dropped). The reset's page stays inside its one
  transaction (the chat-list machine plans no page for it): it rebuilds the holes, which the machine sees through the
  views' wants, and a page in flight from before it writes nothing (the reset epoch above).
- **Event deliveries, the barrier, prebuilt replays**: `dispatch` is `runDispatchEvents`' body, with the delivered
  incoming ids handed to the queued barriers; `barrierPassed` calls each subscriber with them; `replayPrebuilt` is
  `runReplayPrebuilt`'s replay, then the caller's completion.
- **The foreground** (decision 4): when `Account.applicationInForeground` goes from false to true the stored state is
  read and fed as `storeChanged`, so a state the notification extension advanced meanwhile is not taken for a gap.
  Nothing polls on foreground (M7, the owner's ruling on its decision 3), and the channel states are not re-read there:
  feeding a channel's stored state to the channel machine polls it when it differs (`onStoreChanged`), a request; an
  idle channel's next push reads its state afresh anyway.
  `SharedWakeupManager` sets it for every account the app runs (the presence, `primary && inForeground`, is the
  primary's only, so M2a's read missed secondary accounts: their first push after the extension wrote was rejected by
  its guard and polled). A manager built without it (the extension's, the tests') follows `shouldKeepOnlinePresence`.
- **The notification extension** (M2b): on a core-path manager (`standaloneStateManager` reads the same stored switch
  as `accountWithId`, or takes `useLeanSyncCore`), `standalonePollDifference` runs the extension's own core
  (`Impl.extensionCore`, `SyncCorePolicy.kind = .notificationExtension`, made by the first poll). Its read waits for an
  authorized record in `stateView()`; its getDifference goes out with `date: Int32.max` and the `pts_total_limit` read
  again before every try; its difference is replayed keeping the stored date and seq (`.verifiedKeepingStoredDate`; the
  seq since the truth server's drafts, B, its recommended fix taken under the owner's standing instruction of 2026-11-05:
  a date-max difference carries no update without pts, so its answer's seq, which counts them, made the app drop their
  sequenced pushes as already applied, old seed 64; an older seq costs at most a difference on the next gap); the
  channels it names are written owed and reset by the extension core's channel machine after the commit, and the poll
  answers once they have committed (M3 Task 8; a budget that ends first leaves them owed for the app's launch). A
  channel's notification polls the channel on the same core (`standalonePollChannel`, replacing
  `standalonePollChannelOnce` there): one getChannelDifference, retried until answered, committed guarded by the
  channel's state; a too-long answer is the channel's own. It delivers no events, asks no coordinator, never asks
  getState and never resets
  (`extension_never_resets`): differenceTooLong, AUTH_KEY_DUPLICATED and a record without an inner state end the poll
  as done, writing nothing. The core pages a slice's rest itself, so the call answers true when the cycle ends (the old
  path answers false after each slice and `NotificationService` calls it again); a rejected commit polls again from the
  stored state. `status` effects only end the call: `isUpdating` is untouched, as on the old path. Disposed before the
  end (the extension's time budget), the poll's running request or commit is cancelled, nothing is written (a commit
  is one Postbox transaction), and the next poll starts on a new core; unless another run still uses the core (a
  channel's notification polling beside the difference poll, each with its own budget: M2b's minor M5, the owner,
  2026-11-03), which runs on undisturbed and takes the core with it (`extensionRuns`).
- **The recorder** (decision 9, `SyncCoreRecorder`): each host keeps a ring of the last 4096 inputs it stepped, each
  recorded before `step` (so the input of a step that never returns is there) with the effects the step returned, as
  structure only: tokens, spans, kinds, states, error codes, every handle replaced by its number (the same object, the
  same number). No message, name, update or answer is kept, so the JSON (`AccountStateManager.syncCoreRecording()`,
  Debug Settings ▸ "Export sync recording": DEBUG builds, and release builds on the core path) can go into a bug report.
  Replaying a whole recording into a fresh core (`replay()`) gives the recorded effects again
  (`SyncCoreRecorderTests`). Recording costs about 0.1–0.2 µs per input without handles and 2.5 µs for a push of ten
  updates at `-Onone`.
- **Teardown**: `Impl.deinit` calls `SyncCoreHost.tearDown()`: nothing is fed or performed after it, every running
  effect's disposable (a held request, a commit's network stage, the probe) is disposed and the subscribers are dropped
  uncalled. Custom operations are not held, as on the old path.
- **Logs**: `logDifferenceAnswer` per answer, `SyncCoreHost: chain ended, pts …, taken …` per chain end and
  `SyncCoreHost: reset n to pts …` per reset, in place of `DifferenceChainLog`'s summary.

## The push path

### Interpretation and sequencing

`runProcessBatch(groups:)` snapshots in one transaction (`initialStateWithUpdateGroups`), then
`finalStateWithUpdateGroups(..., asyncResetChannels: nil)` checks the common-box sequences. `SequenceSpan` is one rule
for pts, qts and seq: `classify(local:afterHole:)` is `.alreadyApplied` when `local >= end`, `.apply` when not after a
hole and `local == end - count`, else `.gap`. A pts update is `(pts, pts_count)`; a qts update `(qts, 1)`
(`apiUpdateQtsRange` matches only `updateNewEncryptedMessage`; `apiUpdatePtsRange` includes `updateMessageWidgetData`,
a message widget's state edit, which before 2026-10-26 was unsequenced and opened a pts gap on every push); an `updates`
container `(seq, 1)`; `updatesCombined`
`init(seqStart:seq:)`, count `seq - seqStart + 1` (`SequenceSpanTests`). Order: pts updates sorted by end (an
`.updatePts` group is a span without an update), qts updates sorted by end, seq groups sorted by end. An applied span
merges its chats and users, collects its updates and advances its own component (a seq group also takes its date); the
first gap of a kind logs "update pts hole" (qts, seq likewise) and every later unapplied span of that kind is a gap. An
already-applied pts span still collects an `updateWebPage`. Date groups follow, sorted by date; `updatesDate` is the
earliest one's date. Each `.updateChannelPts` group becomes a synthetic empty `updateDeleteChannelMessages`.
`shouldPoll` is set by a `.reset` group, `missingUpdates` by any deferred span; deferred spans are not kept anywhere.

`finalStateWithUpdates` reaches `finalStateWithUpdatesAndServerTime` through `network.currentGlobalTime |> take(1)`. It
builds one `UpdateInterpreter`, calls `apply(_:)` for each update in `sortedUpdates(updates)` order (per-channel updates
first, grouped by channel in dictionary order and sorted by pts; then the rest in the order `finalStateWithUpdates` was
given them: for a pushed batch the sequencing order, pts spans by end, qts by end, seq groups by end, date groups by
date; for a difference its `other_updates` order) and hands `updatedState` and `channelRecovery` to
`finalStateWithChannelRecovery`. `UpdateInterpreter` is a struct with no signal or queue. Its `state` is the state it is
handed: on the push path the snapshot with the sequencing's chats, users and state advances applied, on the difference
path with the difference's state, chats, users and messages added. Its channel states are still the snapshot's, which is
all `updateChannelTooLong` reads from it. `UpdateInterpreter.init` requests a hint-less poll for every
`channelsToPollExplicitely`. `apply(_:)` has 120 case labels (one covers two
constructors; `updateAgentSettings`, and `updateReadFeed` and `updateForYouSettings` (News's settings, stored whole by
`.UpdateFeedSettings`), sit behind the agent and feed API conditions, `updateBotProfileWidget` and
`updateBotProfileWidgetData` behind the bot profile widget's, `submodules/TelegramApi/CLAUDE.md`, "Parking an API") and `default: break`; each
calls one method in a family: Bots 5, Calls 7, Channels 8, ChatList 9, Messages 23, Payments 12, Peers 18, ReadStates
14, Settings 14, Stories 4, Typing 4 (`grep -c 'mutating func apply' Sources/State/Sync/UpdateInterpreter+*`). Typing is kept only when `updatesDate != nil` and
`updatesDate + 60 > serverTime`; a difference passes nil. `updateEditForumTopic` (no pts) edits a stored topic's info
through `.EditForumTopic`, which the replay applies as it applies a `messageActionTopicEdit` service message
(`applyEditForumTopic`, `EditForumTopicTests`); a topic with no stored info keeps none.

The result is an `AccountMutableState`: an ordered `operations` log of `AccountStateMutationOperation` (89 cases) plus
side tables (`peers`, `channelStates`, `storedMessages`, `namespacesWithHolesFromPreviousState`, `displayAlerts`,
`preCachedResources`, ...). Every helper that records an operation goes through `addOperation`, whose switch (no
default) updates the derived tables first (`mergeChats` also writes `apiChats` itself); eight helpers write their side
table directly and append nothing (`addPreCachedResource`, `addPreCachedStory`, `addExternallyUpdatedPeerId`,
`addDisplayAlert`, `addDismissWebView`, `addJoinChatWebViewDecision`, `addSentScheduledMessageIds`,
`setNeedsHoleFromPreviousState`), so batching and `ReplayRejection` never see them and `merge(_:)` copies their tables
on lines of its own; `updateState` records `updatedQts` only when qts differs from the initial state's.

A forum thread whose info `resolveForumThreads` cannot get (`getForumTopicsByID` / `getSavedDialogsByID` failed: in a
push, which asks twice, a history fill or a chat-list page) is stored without it, as before, and is no longer given up:
it is kept in `PreferencesKeys.pendingForumThreadInfos` (across launches) and `managedForumThreadInfoRetries`
(`managedServiceViews`, the app) asks again with the account's backoff (200 ms per failure, at most 5 s) until each is
answered: its info stored (`storeFetchedForumThreads`), or the server answering it deleted, or the peer no longer a
forum (M5c, owner's option 1, both paths: Postbox lists a thread only with its info, so the topic stayed out of its
forum's list; the topic lists' truth sessions found it; `ForumThreadInfoRetryTests`,
`TruthSessionTests.testAPushedTopicWhoseInfoFailsTwiceIsListed`).

`finalStateWithChannelRecovery` recovers channels ("Channels"), runs `resolveForumThreads` ->
`resolveAssociatedMessages` -> `resolveAssociatedStories` -> `resolveMissingPeerChatInfos` in order, and returns an
`AccountFinalState` with `shouldPoll: shouldPoll || hadError || resolveError`, `incomplete: missingUpdates`,
`discard: resolveError`. `followUp` is `.discard` if `discard`, else `.applyThenPoll` if `shouldPoll`, else
`.applyThenAwaitGap` if `incomplete`, else `.apply` (`testFollowUpForEveryFlagCombination`); only `runProcessBatch`
reads it (`grep -rn '\.followUp' Sources`). `resolveAssociatedStories` fetches the stories the
added messages' media are and the stories their replies name (`ReplyStoryAttribute`; the truth server's stories,
owner, 2026-11-05: "Resolve replies too (Recommended)", an approved old-path change: before, it read story media only,
while the core and the history fills resolved both).

### The batch's follow-up and the gap wait

`runProcessBatch` stores the pre-cached resources unless `.discard`, copies `removePossiblyDeliveredMessagesUniqueIds`
on the queue and replays `.verified` in one transaction (nil for `.discard`). Back on the queue, after
`popProcessBatch()`, a replayed state's non-empty events are queued whatever follows (Q4, fixed;
`testResetInBatchCommitsAndDeliversEvents`); then `(.apply, replayed)` does nothing, `(.applyThenAwaitGap, replayed)`
adds `.gapWait` at `.last`, and `(.applyThenPoll, _)`, `(.discard, _)`, `(_, not replayed)` replace the queue with a
`fetchDifference`. A hole thus costs `gapWaitTimeout` and then always one getDifference chain
(`testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait`). Every group pushed meanwhile is lost to the wait: dropped by
`absorbUpdateGroups` while the `gapWait` is last, or queued as a `batchUpdates` behind it that the timer's replace drops
(Q5, open; `testGroupsArrivingDuringGapWaitAreDropped`).

### The replay

`FinalStateReplayer` (no reference to the manager or the network) is the only caller of `replayFinalState`; it logs
"replayFinalState took ...s" above 1 s and records the deleted ids in `messagesRemovedContext`. `Impl.replayer` builds a
new value per read. `applyReplay` has six call sites
(`grep -rn 'applyReplay(' Sources | grep -v '///' | grep -v 'func applyReplay'`): `runProcessBatch`,
`runReplayPrebuilt`, `standaloneReplayAsynchronouslyBuiltFinalState`, `resetRecordedChannelsInline` (all `.verified`),
`applyDifferenceAnswer` (`policy.replayPolicy`) and `ChannelResetCoordinator` (`.unverifiedChannelReset`).
`ReplayPolicy.verifiesTransaction` is true for `.verified` and `.verifiedKeepingStoredDate`; `keepsStoredDate` only for
the latter. `replayFinalState` runs, in order:

1. `ReplayRejection.verify` (verifying policies only): missing snapshot peers (`.missingPeers`, checked before any
   stored state is read); then, if the log has an `.UpdateState`, the stored account state must equal the snapshot's;
   then each channel moved by `.UpdateChannelState` must have the snapshot's stored pts (`channelStateMatches`: equal,
   or neither has a state). `accountStateChanged` wins over `channelStateChanged`, yet every channel is checked and
   logged. A rejection logs "failed to verify final state" and returns nil before any write; callers see only nil.
2. `ReplayPrepass.prepare`: stores `preCachedStories`; computes each previous-state hole start (a channel's cloud
   namespace: `synchronizedUntilMessageId + 1`, else 1, never the stored top, rule 31; any other: stored top + 1, else
   1); scans
   the unbatched log for `.AddMessages` at `.UpperHistoryBlock` (incoming ids, author activity, conference invitations,
   was-scheduled ids); takes the cloud read maxima from `cloudReadInboxMarks`, which leaves out the operations step 5
   skips, judging each channel by the batch's final peers, then the stored ones (so it disagrees with step 5 when the
   batch changes that channel's membership after the operation; only forum-topic counting reads it); keeps only
   incoming and was-scheduled ids that `filterStoredMessageIds` says are not stored yet; then
   `applyWalletTransferMessageIds`.
3. `ReplayContext` (a `final class`, 61 stored properties: inputs, prepass values, accumulators). A class because
   `applyDeleteMessages` passes `_internal_deleteMessages` an optional, hence escaping, thread-stats callback that
   writes an accumulator through `self`.
4. `batchContentAndDeferStateOperations`: adjacent `.AddMessages` at one location merge; scheduled and quick-reply adds
   accumulate; any of the other 85 content operations is a barrier that emits the pending batches in the fixed order
   AddMessages, AddScheduledMessages, AddQuickReplyMessages, then itself (so their relative order within a run is not
   kept). `.UpdateState`, `.UpdateChannelState`, `.UpdateChannelInvalidationPts` and
   `.UpdateChannelSynchronizedUntilMessage` end no batch and go into `StateAdvance`, last value per kind and channel
   (`ReplayBatchingTests`).
5. `applyContentOperations`: 92 labels, no default. `walletTonConnectEvents(operation:)` runs first for each operation;
   then a read-state operation for a stored non-member channel (not a monoforum) is skipped (invariant 30);
   `.UpdateAttachMenuBots` and `.UpdateWalletTonConnectEvent` do nothing; the four state labels are unreachable;
   `.RefreshStoredForumTopics` calls `refreshStoredForumTopics`; the other 85 call one family method: Messages 19,
   Settings 11, Payments 9, ReadStates 8, ChatList 8, Calls 7, Peers 7, Threads 6, Stories 4, SecretChats 3, Typing 3.
   `applyAddPeerInputActivity` drops typing in a stored broadcast channel, all but speaking in its live stream, as TDLib
   does (`BroadcastChannelTypingTests`): its header showed the channel's own typing while someone wrote as the channel in
   its discussion group (#385), which only an update addressed to the broadcast itself can do (inferred from the code,
   no server log seen).
   `applyUpdateMessagesPinned` tags the stored messages; a pin of one that is not stored becomes a hole of its id in the
   pinned tag, so the chat fetches it when it shows its pins (`PinnedMessagesUpdateTests`).
6. `applyStateAdvance`, after all content: the account state (`applyUpdateState` force-casts the stored state and keeps
   the stored date and seq under `keepsStoredDate`), then every channel pts, every `invalidatedPts`, every
   `synchronizedUntilMessageId`. Channel writes create a missing `ChannelState` (pts 0 for the last two) and overwrite
   unconditionally.
7. `finalize()`, 24 steps in order: `addHolesFromPreviousState`, `applyForumTopicListResets`,
   `applyMessageThreadStatsDifferences`, `applyPeerActivityTimestamps`, `applyStickerPackOperations`,
   `addRecentlyUsedStickers`, `applySlowModeTimeouts`, `applyRecentGifs`, `addRecentlyUsedGuestChatBots`,
   `invalidatePeerGroupStats`, `addSecretChatTypingActivities`, `processAddedSecretMessages`,
   `clearTypingOfSecretMessageAuthors`, `applyLangPackDifferences`, `applyUpdatedThemes`,
   `applyWebBrowserSettingsUpdates`, `applyUpdatedWallpapers`, `addSecretMessagesToIncomingIds`,
   `reconcileWalletTransferMessages`, `deletePossiblyDeliveredMessages`, `requestChatListFiltersSyncIfNeeded`,
   `synchronizeStoriesOfFeedPeers`, `applyStarsReactionsDefaultPrivacy`, `applyLiveTypingDraftUpdates`.
   `addHolesFromPreviousState` adds, for each prepass start, a hole up to one below the batch's highest
   `.UpperHistoryBlock` id in that peer and namespace (`Int32.max` when the batch stored none there), in `.everywhere`
   and, from 1, in `.tag(.pinned)`; it adds none when that bound is below the start (the batch's top there is at or
   below the start). `applyLiveTypingDraftUpdates`: a message cancels its chat's live draft; when the draft was stored before the batch and
   the message is by the draft's author, the message takes over its row (`withUpdatedCustomStableId`, in
   `applyAddMessages`), also when the draft's last update comes in the same batch, and only one message per replay
   does (`ReplayContext.liveTypingDraftStableIdsTakenByMessages`: a replay's messages can come in several add
   operations). A message by the draft's author, or a stop (the local Stop button dates it by the server's clock),
   ends the draft (`Transaction.markTypingDraftFinished`, in memory for 5 minutes, with the end's date plus 2 s after a
   message, `liveTypingDraftMessageEndSlack`, or 5 s after a stop, `liveTypingDraftStopSlack`, which the local Stop button
   records again when its request completes, stopping a draft that came back meanwhile); an update of an ended draft dated no later than that is dropped, and a
   later one is a new draft (a bot can reuse a draft id). Recorded per key for the draft's own id, so a message in one topic does not
   end another topic's draft (`LiveTypingDraftReplayTests`). `deletePossiblyDeliveredMessages` deletes for everyone each outgoing message that the final state
   confirmed (`updatedOutgoingUniqueMessageIds`) and whose unique id is in the caller's
   `removePossiblyDeliveredMessagesUniqueIds`. Fire-and-forget: `applyLangPackDifferences` and `applyUpdatedThemes`
   start account-manager transactions capturing copies (`[langPackDifferences = ...]`, `[updatedThemes = ...]`), never
   the context; decrypted secret media goes through `storeResourceData`; `applyDeleteMessagesWithGlobalIds` and
   `applyUpdateMinAvailableMessage` start `mediaBox.removeCachedResources`, and so, for secret-chat messages, do
   `applyDeleteMessages`, `applyUpdateSecretChat` and `processAddedSecretMessages` through `_internal_deleteMessages` or
   `_internal_clearHistory`.
8. `buildResult`: `AccountReplayedFinalState` (29 stored fields), built last inside the transaction because its wallet
   transfer updates read it; an `updateSentWalletTransaction` with an empty `msgHash` is dropped.

`StoreMessage(updating:attributes:tags:)` rebuilds a stored message with new attributes and tags; its 7 call sites are
all in the replay (`grep -rn 'StoreMessage(updating:' Sources` also hits one comment, in `StateReplay+Messages.swift`;
`StoreMessageUpdatingTests`).

### Secret chats and the qts acknowledgement

`updateEncryption` -> `.UpdateSecretChat`; `updateNewEncryptedMessage` -> `.AddSecretMessages`;
`updateEncryptedMessagesRead` -> `.ReadSecretOutbox`; `updateEncryptedChatTyping` -> `.AddPeerInputActivity`; a
difference's `new_encrypted_messages` -> one `.AddSecretMessages`. `applyAddSecretMessages` appends each message to the
`SecretIncomingEncrypted` operation log and records its chat in `peerIdsWithAddedSecretMessages`, decrypting nothing;
finalize step 12 (`processAddedSecretMessages`) goes through those chats and repeats the encrypted and decrypted passes
until the chat's keychain stops changing, and step 18 adds the decrypted ids to the incoming ids. The harness never
decrypts (`UnusedEncryptionProvider` traps). `reset()` installs the acknowledgement: `appliedQtsPromise` (set only by
`runDispatchEvents`) combined with `shouldKeepOnlinePresence`, nil and offline skipped, `distinctUntilChanged`, 0
skipped, then `messages.receivedQueue(maxQts:)`, errors swallowed (`testAppliedQtsIsAcknowledgedWithOneReceivedQueue`).

### Events

`AccountFinalStateEvents` has 36 stored fields (`testStoredFieldCountMatchesEveryInitAndUnion`); `init(state:)` takes 29
from `AccountReplayedFinalState` and 7 from the mutable state. `union(with:)` treats `other` as the later replay: lists
append, sets unite, flags OR, current-state values (balances, wallet, agent settings and auction state, web pages, typing) take the
later value, read maxima, `updatedMaxMessageId`, `updatedQts`, `delayNotificatonsUntil` the maximum
(`AccountFinalStateEventsUnionTests`). `isEmpty` decides whether a `dispatchEvents` is queued; `delayNotificatonsUntil`
and `updatedMaxMessageId` stay as its terms (`testOwnPresenceOnlyBatchStillQueuesProcessEvents`,
`testAnotherUsersPresenceOnlyBatchQueuesNoProcessEvents`).

`AccountStateEventHub` (built in `Impl.init`, no reference back) has 25 `ValuePipe`s (no replay), 3 replaying `Promise`s
(`termsOfServiceUpdate`, `appUpdateInfo`, `contactBirthdays`) and 6 subscriber contexts (`grep -c '= ValuePipe<'` and
`grep -c '= Promise<'` on the file). `dispatch(_:completed:)` (1) starts the transaction that reads the notification
messages; (2) before returning, in order: `reactionNotificationsPipe` (always; only reactions younger than 20 s),
`displayAlertsPipe`, `dismissBotWebViewsPipe`, `joinChatWebViewDecisionsPipe`, `externallyUpdatedPeerIdsPipe`,
`authorizationListUpdatesPipe`, `deletedMessagesPipe` (each only when non-empty), `updateConfigRequested`,
`isPremiumUpdated`; (3) on the queue, one `notificationMessagesPipe` value per dispatch (empty included: each incoming
id's `messagesForNotification`, then the was-scheduled messages as one entry), then `completed()`.
`dispatchAfterNotificationMessages(_:)` then delivers typing, web pages (a nil page included), balances, wallet updates, agent
settings, revenue and auction states, emoji game info (a Postbox write), calls, call signaling, group calls, stories, thread read
states, sent scheduled ids, delivery reports and conference invitations, in that order (`AccountStateEventHubTests` pins
only that web-page updates, nil removals included, arrive before the sent scheduled ids). The hub's subscription
generators and `modify...` methods hop with `queue.async`, which is always inline (their callers are already on the
queue).

## The poll path

### `DifferencePolicy`: app vs extension

`Impl.fetchAndApplyDifference(policy:)` is one attempt for both pollers: `runFetchDifference` (`.mainApp`) and
`standalonePollDifference` (`.notificationExtension`) are its two call sites. The table on `DifferencePolicy` says what
differs:

- Stored state: `.mainApp` reads in one transaction the `AuthorizedAccountState`, whether the app configuration has the
  key `ios_disable_parallel_channel_reset_v2` (presence disables parallel resets), `currentPtsTotalLimit`, and (unless
  disabled) the `invalidatedChannels` records of an earlier run or of a refused replay (`validityMarker !=
  currentValidityMarker`, peer stored); after `deliverOn(queue)` those records go to `addAsyncResetChannels` before the
  request is built. With the key set it reads only a refused replay's records (`recordedChannels`, below).
  `.notificationExtension` waits on `postbox.stateView()` for an `AuthorizedAccountState`, `take(1)`, no hop.
- `pts_total_limit`: fixed for the app's attempt (`ptsTotalLimitBox`; retries resend it), read before every try in the
  extension. Each slice or follow-up poll is a new operation and reads everything again.
- `requestDate(storedDate:)`: stored date vs `Int32.max`; `replayPolicy`: `.verified` vs `.verifiedKeepingStoredDate`
  (`testStandalonePollSendsMaxDateAndKeepsStoredDate`).
- Channel resets: asynchronous in the app (a closure that hops with `queue.async` into `Impl.addAsyncResetChannels`)
  unless the key is set; inline in the extension (`asyncResetChannels: nil`).
- A refused replay's inline resets (old seed 1 of the iterate gate; owner, 2026-11-04: "Record invalidated
  (Recommended)", an approved old-path change): an inline reset's dialog (its read marks, the channel's pts) rides in
  the difference's final state, so a replay refused by a concurrent commit (the app's or the extension's moving the
  account state) dropped it, and nothing asked the channel again: the extension's poll ends, and the next poll starts
  past the update that named it. `finalStateWithChannelRecovery` reports the channels it reset inline
  (`AccountFinalState.inlineChannelResets`); on `.replayRejected`, `applyDifferenceAnswer` records them in
  `invalidatedChannels` in a transaction of their own (`recordRefusedInlineChannelResets`), marked
  `refusedReplayChannelResetMarker` (0, never a launch's marker), so the app's next poll in the same launch reads them:
  through the coordinator, or with the key set (where it reads no other record), in a step of its own after the
  difference (`resetRecordedChannelsInline`: one `resetChannels`, a `.verified` replay that drops their records; refused,
  the records stay for the next poll; owner: "Own inline step (Recommended)"). Not an account reset. Tests:
  `testAChannelResetInARefusedExtensionReplayStillReachesTheStore`,
  `testAChannelResetInARefusedReplayOfTheAppStillReachesTheStore`.
- An inline reset cut off before its replay (the extension's budget gap; the owner, 2026-11-06: "Let's resolve The
  extension's budget gap", the record-ahead fix a recommended option taken under the owner's standing instruction of
  2026-11-05; an approved old-path change): the extension's time budget can dispose its poll while the reset's
  `getPeerDialogs` is in flight, so no replay runs and nothing was recorded; when another writer then moves the
  account state past the update, no later difference names the channel. `finalStateWithChannelRecovery` records the
  channels it resets inline before the request (`recordInlineChannelResetsAhead`: the same records, marker 0, in a
  transaction of their own), and the replay that applies the reset drops them in its transaction
  (`dropInlineChannelResetRecords`); a refused replay keeps them. The core path had no gap: it records the channels
  owed in the difference's commit, before its reset. Test:
  `testAChannelResetCutOffByTheExtensionsBudgetStillReachesTheStore`.
- No inner state: the app sends `updates.getState` (plain `retryRequest`: AUTH_KEY_DUPLICATED is retried like any
  error), writes it with `changedState(...)` when a state is stored, and returns `.noInnerState`; the extension returns
  `.noInnerState` with no request.
- Events: dispatched by the app, dropped by the extension.

`requestDifference` sends `updates.getDifference` with the state's pts and qts, `requestDate`, no `pts_limit` or
`qts_limit`, and flags bit 0 exactly when a `pts_total_limit` is given. `retryingDifferenceRequest` turns 406
AUTH_KEY_DUPLICATED into a nil answer and retries every other error through `retryRequest` (0.2 s more per failure, 5 s
cap, no limit).

### Outcomes

`applyDifferenceAnswer` returns `.authKeyDuplicated` for nil and `.tooLong(replyPts:)` for `differenceTooLong`, writing
nothing. Otherwise it snapshots (`initialStateWithDifference`); if the snapshot's state differs from the request state
(pts, qts, date, seq) it logs "pollDifference initial state ... != current state ..." (old name kept in the log) and
returns `.stateChangedMeanwhile`. Else it builds `finalStateWithDifference`, hops with `deliverOn(queue)`, stores the
pre-cached resources and replays in one transaction under `policy.replayPolicy`: `.applied(_, isSlice:)` (true only for
`differenceSlice`), or `.replayRejected` when `verify` refuses. It does not read `followUp` (Q10). `DifferenceOutcome`
has six cases: `applied(_, isSlice:)`, `tooLong(replyPts:)`, `authKeyDuplicated`, `stateChangedMeanwhile`,
`replayRejected`, `noInnerState`.

`runFetchDifference` sets `currentIsUpdatingValue = true`, starts the attempt and handles the outcome in `handleResult`,
run by `queue.async` inside the `next` handler (no trailing `deliverOn`: Q13). Every outcome is handled and there is no
default: five arms, `.applied` split by `isSlice` and the restart arm shared by three outcomes. Every arm but `.tooLong`
starts with `removeFinishedPoll()` (`consecutiveResetCount = 0`, `popFetchDifference()`) and acts only if a poll was
popped; an arm that acts ends with `startFirstOperation()`:

- `.applied(_, isSlice: true)`: union the events; `addOperation(.fetchDifference(id, events), .first)`.
- `.applied(_, isSlice: false)`: union; `differenceChainLog?.logEnd(endPts:)`; `finishPollCycle(events:)`.
- `.authKeyDuplicated`: `logEnd(endPts: nil)`; `finishPollCycle(events: currentEvents)` (Q2, fixed;
  `testAuthKeyDuplicatedEndsTheCycle`).
- `.stateChangedMeanwhile`, `.replayRejected`, `.noInnerState` (the restart arm): `logEnd(endPts: nil)`;
  `insertDispatchEvents(currentEvents)` when non-empty; `replaceOperations(with: .fetchDifference(id, empty))` at once,
  no delay; the cycle goes on (`testStateChangedDuringGetDifferenceAppliesNothingAndPollsAgainFromTheNewState`,
  `testNoInnerStateBootstrapsWithGetState`). No harness test reaches `.replayRejected` on this path.
- `.tooLong(replyPts:)`: the reset, below.

### Slices and the difference's final state

A `differenceSlice` is replayed (its intermediate state stored) and the chain goes on with a new `fetchDifference` at
the head that reads that state; all slices' events are unioned and delivered once at the chain's end
(`testSliceChainContinuesFromIntermediateState`). `finalStateWithDifference` takes the state from `difference.state` or
`differenceSlice.intermediateState` (`differenceEmpty` keeps pts and qts, takes date and seq), merges chats and users,
adds every `new_message` as `.AddMessages` at `.UpperHistoryBlock` with no sequence check, keeps the full `topics` for
`resolveForumThreads` (`addAnswerForumTopics`) and applies all of them to the stored topics
(`.RefreshStoredForumTopics`, after the new messages), adds `new_encrypted_messages` as one `.AddSecretMessages`, and
passes `other_updates` to `finalStateWithUpdates` with `shouldResetChannels: true` and `updatesDate: nil`. Its snapshot
goes through `initialStateWithPeerIds`, which force-unwraps the stored state (G9).

### `differenceTooLong` and the account reset

The `.tooLong` arm notes the reply pts in the chain log, increments `consecutiveResetCount` and runs
`_internal_resetAccountState(... pts: replyPts)`, wrapped in `delay` when `consecutiveResetDelay(count) > 0` and held in
`accountResetDisposable`. Only the reset's completion pops the poll and adds `.fetchDifference(id, currentEvents)` at
`.first`; until then the poll stays at the head, `isUpdating` stays true and the chain goes on (Q1, fixed).
`consecutiveResetDelay` is a `static var`: 0 for n <= 1, else `min(60, 2^min(n-2, 6))` s, so n = 2...9 waits 1, 2, 4, 8,
16, 32, 60, 60; any other outcome resets the count (`testConsecutiveResetDelayDefaultCurve`,
`testConsecutiveResetCountStartsOverAfterAPollWithoutReset`). `accountResetDisposable` is disposed only in
`Impl.deinit`; `reset()` leaves it because only its completion removes the running poll
(`testAResetWaitingOutItsBackoffDoesNotRunAfterItsManagerIsReleased`).

The reset (`ResetState.swift`) sends no `updates.getState`. `fetchChatList(location: .general, ...)` sends
`messages.getDialogs` (folder 0, limit 50, `retryRequest`) and `messages.getPinnedDialogs` (`retryRequestIfNotFrozen`)
in parallel, then one `messages.getDialogs` (limit 32) per referenced folder; then `resolveUnknownEmojiFiles` and
`resolveForumThreads(fetchedChatList:)`, which requests only the topics the answers did not carry in full
(`FetchedChatList.answerThreadInfos`, "Forum topics an answer carries" below). `dialogsNotModified` completes the reset without writing: pts stays, so the
next getDifference meets differenceTooLong again, on the backoff
(`testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`).

The ghost tail is deleted inside the reset's transaction, without asking the server (spec section 3 point 3, as amended
2026-10-24). After the top messages and reply targets are stored, `storedCloudMessagesAboveTopMessages` reads, for each
fetched dialog, every stored Cloud id above the higher of its `top_message` and the highest Cloud id the fetched page
carries for it (0 when neither), in pages of `StoredMessageConfirmation.ghostTailPageLimit` (1000), for private chats,
basic groups and channels, and `deleteStoredMessagesAsReceivedDeletion` deletes every one of a private chat or basic
group as a received deletion (cached media and deletion events included). A dialog's `top_message` is its chat's newest message when the server builds the
answer, so such a message was deleted during the gap or is newer than the answer. A newer one (the account's own reply,
sent while the reset was in flight) has a pts above the reply pts the reset installs, so the follow-up getDifference
delivers it again (`testResetDeletesAMessageNewerThanTheAnswerAndTheFollowUpDifferenceBringsItBack`). A chat another
writer moved past the answer while the reset ran (the core path's channel machine, the old path's channel polls, the
notification extension) keeps what is stored above its top instead, since nothing would deliver it again and the next
message in order above it would leave a hidden gap: when the account's stored pts is past the reset's and the reset
keeps it (the core path; the old path installs the reset's, below them), a private chat or basic group, anchored at its
newest stored message so that in-order delivery clears only above what it keeps, under the reset's hole for its next
fill to confirm the ones deleted during the gap (`HiddenGapTests`' `testAnAccountResetKeeps…`). With the account past
the reset's pts every listed private chat and basic group is so anchored, its top stored `.Random` under the reset's
hole too: the writer past the answer may have deleted that top since, which the reset cannot tell (its record of recent
deletions is per process), so the chat's next fill confirms it
(`testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm`; owner, 2026-11-20). Its anchor is the higher
of that and its top: a top this process deleted while the answers were in flight is not stored (D2), and an anchor
below it would let in-order delivery clear the reset's hole over the ids between them
(`testAnAccountResetPastTheAnswerAnchorsNoLowerThanATopDeletedInFlight`). A private chat's or basic group's top, for its
ghost tail and for this anchor, is the higher of its dialog's `top_message` and the highest id the page carries for it
(`fetchedChatTopMessageIds`): the pinned chats' answer, merged over the root page's, can carry an older top
(`testAnAccountResetPastTheAnswerAnchorsAtThePagesHighestTop`). With the account not past the answer such a chat is
anchored at the highest top the write stored, whose store as a dialog's top cleared the reset's hole above it, and at
the page's top when it stored none (`testAnAccountResetAnchorsAtTheTopItStoredWhenTheRootPagesHigherTopWasDeletedInFlight`,
`…WhenThePinnedAnswersHigherTopWasDeletedInFlight`). A channel keeps them
whatever its pts (owner decision 2026-11-20): a post a history fill stored after the answer is above its top and still
on the server, and deleting it took it out of an open chat until the channel's difference brought it back. With the
channel's pts at or past its answer's nothing there is a ghost (its pts has seen every deletion up to the answer); a
channel whose pts the reset moves or first writes (`invalidatedPts` set, for the latter when it stored messages before)
may keep one deleted during the gap, which its history's validation removes once a fill below the reset's hole shows
it; until the channel is opened such a post is its chat list's preview, as after a too-long answer (owner,
2026-11-20: accepted) (`testAnAccountResetAtTheAnswerKeepsAPostAFillStoredAfterIt`, `…OfAMovedChannel…`,
`testHistoryValidationRemovesAMovedChannelsGhostAboveItsTop`, `testResetKeepsAChannelPostAboveTheTopWithoutAsking`).
Every chat whose answer is older than what is stored has its read state checked with the server again
(`setNeedsIncomingReadStateSynchronization`) and its counters left unconfirmed: a chat keeping messages above its top (a
channel on either path; a private chat or basic group with the account past the reset's pts), whose kept message
counted when it came and is left out of the answer's counts written over that count
(`testAnAccountResetPastTheAnswerRechecksTheReadStateOfAChatKeepingMessages`,
`testAnAccountResetRechecksTheReadStateOfAChannelKeepingAPostAboveItsTop`; owner, 2026-11-20), and, since a deletion or
an outgoing read applied after the answer is not in it either, every listed private chat and basic group with the
account past the reset's pts and every listed channel whose stored pts is past its answer's
(`testAnAccountResetPastTheAnswerRechecksEveryListedChat`, `testAnAccountResetRechecksAChannelPastItsAnswer`; owner,
2026-11-21). With the account past the reset's pts, the messages a private chat or basic group keeps above its top are
asked about right after the write (`messages.getMessages`, `confirmStoredMessages`, retried until answered while the
account's state manager lives, which holds it: `accountResetFollowUps`; the poll after the reset does not wait for it, and
a relaunch leaves them to the chat's next fill), and one the server no longer has goes as a received deletion, unless it
was written again meanwhile: it does not stay the chat's newest message and preview until its next fill
(`testAnAccountResetPastTheAnswerConfirmsTheMessagesKeptAboveATop`, `…KeepsAConfirmedMessageAboveATop`,
`…KeepsAKeptMessageWrittenAgainWhileAskedAbout`, `testAnAccountResetsConfirmationOfKeptMessagesEndsWithTheAccount`). A push the reset keeps
queued for a local read the server has not got yet (R-3) stays, with `thenSync`, so the chat is validated once the push
has committed, on either path (the core path's commit queues the validation: `syncCoreReadStateCommit`,
`testAPushQueuedToSyncAfterItIsValidatedOnceItCommits`; owner, 2026-11-23)
(`testAnAccountResetsReadStateRecheckKeepsAQueuedPush`). The
chat-list hole fill does not move pts, so it would lose such a message for good: it leaves the ghost tail alone
(`testChatListFillLeavesStoredMessagesAboveTheTopAlone`), and a chat beyond the reset's first page keeps its ghost tail
when its page is fetched later (`ResetGhostTailTests`, `ArchivedDialogGhostTailTests`,
`testResetGhostTailDeletionFiresTheReceivedDeletionEventsOnce`).

The writes are one transaction inside `withResolvedAssociatedMessages(..., resolveThreads: false)`. Answers older than
`FetchedAnswerAge.maximum` (the 300 s deletion record minus `min(30, lifetime/2)`: 270 s) write nothing and restart
the whole fetch after `FetchedAnswerAge.staleRestartDelay(n)` (1 s doubling to 60 s, no limit). Otherwise:
every non-secret chat with a row in the chat-list index table (`chatListGetAllPeerIds`: every chat whose history or
inclusion Postbox has recorded, listed or not; a stored peer with neither is skipped) is excluded and gets a Cloud hole
over `1...Int32.max-1` (forums and monoforums per thread too), and so does every other listed non-secret chat: one that
never stored a message has no row whatever its hole index holds (an empty fill may have emptied it), and anchored at a
top deleted in flight it had nothing below the anchor held (`testAnAccountResetHolesAListedChatWithoutAChatListRow`;
the model holes every chat); the root and `group(1)` lists are emptied except secret
chats; peers are stored (`updatePeers`), and top messages (`.UpperHistoryBlock`) and reply targets (`.Random`) are
stored through `fetchedMessagesWithoutRecentDeletions`; the ghost tail is deleted; read states are reset; chat-list
holes are rebuilt; a channel's pts and `invalidatedPts` move only when its pts differs, `invalidatedPts` never lowered
(`testResetInvalidatesChannelsWhosePtsMoved`, `testResetNeverLowersAChannelsInvalidatedPts`), and a channel without a
state gets one with `invalidatedPts` the answer's pts when it stored messages before the write
(`testAnAccountResetGivesAFreshChannelItsTopAsAnchor`; one storing nothing, as every channel of a first launch, none:
`testAnAccountResetLeavesAFreshChannelStoringNothingVerified`); unread counters are
reindexed; finally the stored pts becomes the reply
pts with qts, date and seq kept, so the follow-up still fetches the gap's encrypted messages (G10, fixed;
`testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`). Emoji files and stories fetched on the way are stored in
their own transactions first.

### `pts_total_limit`, the Debug override, logs

`currentPtsTotalLimit(transaction:)`: `StateSyncDebugSettings.ptsTotalLimitOverride` first, in every build (>= 1: that
value; below 1: nil); else the app-configuration key `pts_total_limit` as a finite `Double`: absent or not a number ->
`defaultPtsTotalLimit` (10000); below 1 -> nil (no limit); at or above `Int32.max` -> `Int32.max`; else truncated. A
string value counts as absent. Both pollers read it (`PtsTotalLimitTests`, `PtsTotalLimitNotificationExtensionTests`,
`PtsTotalLimitDebugOverrideTests`). The override is stored under `PreferencesKeys.stateSyncDebugSettings` and written by
`updateStateSyncDebugSettings(engine:_:)`. `DifferenceChainLog` (app only) is created on a chain's first request:
`noteRequest(pts:)` per request, `noteTooLong(replyPts:)` per differenceTooLong (not a chain end), `logEnd(endPts:)`
once per chain; `logDifferenceAnswer` logs each app answer. The extension's own line here is "standalonePollDifference:
differenceTooLong, leaving the reset to the app".

`LaunchSyncTimeline` (main app's account networks only, `Network.launchTimeline`, one per account per process) logs
`[LaunchSync]` lines toward a current chat list: the first Postbox open, network creation, the app's hand-off of the
primary account to the chat list and its publish of every account (`primaryReady`, `accountsPublished`, marked by
TelegramUI through `launchSyncMark`), the wakeup manager's `.always` and the master client, the connection's resume and first connection, idle; every poll
(`requestDifference` notes each start, a retry included, and its first answer or error); every change of the title's
state (`Account.networkState`, the first `online` marking `titleCleared` and logging a summary that repeats every
milestone, since lines before the app applies its logging settings are lost) and of `isUpdatingChatList`; on the core
path what started each chain (`syncCoreChainCause`: the latest input that queued a poll, `launch`, `sessionReset`,
`pushGap`, else `restart`, named at the chain's first read; a push of covered resets alone names none). With `TG_LAUNCH_SYNC_REQUESTS=1` in the environment a
wrapper engine (`LaunchRequestCountingNetworkEngine`) counts the requests sent before the title clears by method; without
it the request path has none of it. `tools/launch_sync_timeline.py` drives cold launches on a simulator and reports them
(`LaunchSyncTimelineTests`, `LaunchSyncTimelineLaunchTests`, `LaunchRequestCountingNetworkEngineTests`).

### The notification extension

`standalonePollDifference()` queues nothing and never touches `isUpdating`: false after `.applied(_, isSlice: true)`,
true after every other outcome, the value and its completion delivered in one `queue.async` inside the last inner signal
(Q13). On differenceTooLong nothing is written and it reports done; `_internal_resetAccountState` is called only from
`runFetchDifference` and its own stale restart (Q3, fixed; `testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp`).
Without an inner state: true, no request (`testNoInnerStateReportsDoneWithoutARequest`). `NotificationService.swift`
polls a CloudChannel push with `standalonePollChannelOnce` and any other with `standalonePollDifference()` under
`restartIfError` (false -> restart, one per slice); both under `timeout(min(pollBudget, remainingBudget()))`,
`pollBudget = 15.0`, `remainingBudget()` = `max(0.5, startTimestamp + 25 - now)`.
`grep -rn '\.reset()\|addUpdates(\|addUpdateGroups(' Telegram/NotificationService` finds nothing.
`standaloneReplayAsynchronouslyBuiltFinalState` (only caller `standalonePollChannelOnce`) replays `.verified` outside
the queue and ignores the result.

## Channels

### Entry points

`pollChannel` is the only `updates.getChannelDifference` call site (`grep -rn 'getChannelDifference(' Sources`).

1. Push gap poll: `finalStateWithUpdateGroups` always calls `finalStateWithUpdates` with `shouldResetChannels: false`;
   `finalStateWithChannelRecovery` polls each channel on its own `updatedState.branch()`, all at once (`combineLatest`),
   merging back in array order; replayed `.verified` while `processBatch` holds the head.
2. View poll: `pollChannelOnce` via `keepPollingChannel`, replayed as a `replayPrebuilt` at `.last`.
3. Extension poll: `standalonePollChannelOnce`, replayed outside the queue.
4. Difference path (`shouldResetChannels: true`): every channel to recover, polls and gaps alike, is reset with
   `resetChannels`, never polled: inline when `asyncResetChannels` is nil (extension, or the app with the key), one
   `resetChannels` call and one `messages.getPeerDialogs` for all, whose state REPLACES the batch's
   (`assert(states.count == 1)`); otherwise through `ChannelResetCoordinator`, called whenever the batch has a channel
   to recover, with an empty list when none of those channels has a peer (which still creates the coordinator's
   context); a difference with nothing to recover does not call it.

A channel to recover whose peer is not in `updatedState.peers` is logged and skipped on both paths.

### Recovery requests

`ChannelRecoveryRequests` holds `polls: [PeerId: Int32?]` (a key is a poll request; the value an `updateChannelTooLong`
pts hint), `gaps: Set<PeerId>` and `lastMessageDates: [PeerId: Int32]` (layer 234's `last_msg_date`), all private. `requestPoll(_:ptsHint:)` inserts with `updateValue(_:forKey:)` only
when the key is absent (first hint wins); `noteUnknownChannelState` is a hint-less request; `markGap` reports only a
channel's first gap; `channelIds` is `Set(polls.keys).union(gaps)`, rebuilt per read (`ChannelRecoveryRequestsTests`).
Sites (`grep -n 'requestPoll\|noteUnknownChannelState\|markGap' Sources/State/Sync/UpdateInterpreter*.swift`):
`applyChannelTooLong` (hint), `applyPinnedForumTopics` without an order (CloudChannel peers only), `applyChannelWebPage`
on a pts hole (a poll, not a gap), five `noteUnknownChannelState` (delete, edit, web page, new message, pinned messages
of a channel without a snapshot `ChannelState`), four `markGap` (delete, edit, new message, pinned messages), and
`UpdateInterpreter.init` (G1, fixed; `ChannelPollSiteTests`, `testUpdateForChannelWithoutStatePollsChannelDifference`).

Channel pts rule (the same five updates), against `updatedState.channelStates`: `local >= pts` skipped,
`local + ptsCount == pts` applied (advancing the channel pts), else a gap (a poll request for the web page); skipped,
gapped or unknown-state updates are not applied and the poll's or reset's answer brings the content. An applied new or
edited message gets `ChannelMessageStateVersionAttribute(pts:)`; a new one advances `synchronizedUntilMessageId`.
`applyChannelTooLong` does nothing when a poll is already requested and skips when the channel pts of
`UpdateInterpreter.state` (the batch's STARTING snapshot's) is >= the hint; the hint never sets the poll's pts. Since
layer 234 the update can carry `last_msg_id` and `last_msg_date` (flags.1: it stood for a new message too large to
push; also set in a difference, for the last skipped message). When the channel is to be polled (requested now or
already) and both are present, the date is noted (`noteLastMessageDate`, the latest wins). Only the asynchronous reset
uses it: `finalStateWithChannelRecovery` adds `.RaiseChatListMinTimestamp(date)` for each channel it hands to
`asyncResetChannels`, so the difference's replay sorts the dialog at that date (through
`updatePeerChatInclusionWithMinTimestamp`: it never lowers the minimum and never includes a peer that is not
included) until the reset is replayed. Every `resetChannels` call, answered or not, and every `pollChannel` answer add
`.RestoreChatListMinTimestamp`, which lowers a channel's minimum back to its `creationDate` (its join date, the value
`updatePeers` keeps) when it is above it; a reset not yet replayed when the app quits runs again from its persisted
invalidated-channel record. The push path and the inline reset store the message in the same replay and raise
nothing; an update skipped by pts notes nothing (`ChannelTooLongLastMessageTests`). Old path only: the core path's
difference commit passes `raisesTooLongChannels: false` and ranks the channel by its in-memory top instead
(`syncCoreChannelTooLongTops`, "The core path"), and the shared `applyPeerDialogs`/`applyChannelDifference` restore
nothing.

Snapshots: `initialStateWithPeerIds` loads stored `ChannelState.pts` into `channelStates` and puts an active channel in
`channelsToPollExplicitely` when it has no stored Cloud top message or is stored as a non-member.
`activeChannelsFromUpdateGroups` keeps member channels with a `.personal` access hash among the peers requiring local
chat state; `activeChannelsFromDifference` keeps every member channel of the difference (G8, open).

### `pollChannel` and `resetChannels`

`pollChannel` sends `getChannelDifference` with `flags: 0`, `filter: .channelMessagesFilterEmpty`,
`pts: max(pollPts, 1)`, `limit: 100` (2 in DEBUG), `pollPts` being the given state's channel pts or 1; on the push path
that is the batch's interpreted branch. CHANNEL_PRIVATE and CHANNEL_INVALID give `.channelUnavailable`; every other
error is retried by `retryRequest` without limit (C5). A peer without an input channel gives `.noInputChannel`: no
request, no error (`testChannelGapForAChannelWithoutAccessHashAppliesTheBatchWithoutARequest`). Only
`.channelUnavailable` sets `hadError`, making the batch `.applyThenPoll`
(`testChannelPollAnsweredChannelPrivateAppliesTheBatchThenPolls`). All three answers add
`.RestoreChatListMinTimestamp` for the channel (Recovery requests, `applyChannelTooLong`).

- `channelDifference`: channel pts := the answer's; new messages stamped with it, added at `.UpperHistoryBlock`,
  advancing `synchronizedUntilMessageId`; `other_updates`
  through `pollChannel`'s own 7-case switch, not
  `UpdateInterpreter` (D4); the answer's `topics` refresh the stored topics (`.RefreshStoredForumTopics` with the
  channel, so a deleted topic needs no message); then `resolveForumThreads(state:)` and `resolveAssociatedStories`. The flags are bound to
  `_` in all three arms: `final` is never read and a partial difference is not continued (C4).
- `channelDifferenceEmpty`: the pts only; the state is still replayed.
- `channelDifferenceTooLong` with a `.dialog` pts: pts and `invalidatedPts` := the dialog pts; previous-state hole; a
  topic-list reset; the top message at `.UpperHistoryBlock` (advancing `synchronizedUntilMessageId`), the rest at
  `.Random`; read state and unread counter keys reset; the answer's `topics` refresh the stored topics, as above.
  Without a pts: `assertionFailure()` and `.applied` with nothing
  applied (C8). No harness test answers `channelDifferenceTooLong`.

`resetChannels` sends one `messages.getPeerDialogs`; any error gives nil, no retry, two identical catch arms (C6). It
first adds `.RestoreChatListMinTimestamp` for every channel it was asked to reset, answered or not; the answer
(`applyPeerDialogs`) refreshes the stored topics with its `topics` (with the chat when the answer has one dialog). Per
`.dialog`: read state, unread counter keys (top message non-zero), channel pts and `invalidatedPts` (the dialog pts),
notification settings, chat inclusion, autoremove timeout, a topic-list reset (failing locally with no request for a
channel that is neither forum nor monoforum); top messages at `.UpperHistoryBlock`; previous-state hole and
`synchronizedUntilMessageId`; then `resolveAssociatedMessages` and `resolveAssociatedStories` (C2, fixed:
`testChannelResetStoresFetchedReplyTarget`, `testSynchronousChannelResetRequestsReplyTargetOnce`).

### `ChannelResetCoordinator`

`Impl` owns it as a `private lazy var` with its queue, replayer and validity marker (a random `Int64` per Impl); its
`cycleEnded` holds the Impl weakly and calls `channelResetsEnded`. `Impl.addAsyncResetChannels` asserts that a
`.fetchDifference` is the head and drops the request otherwise. One `ChannelOperationsContext` (`pendingChannels`,
`channelResults`, the chain's `events`, `differenceChainEnded`) serves a cycle and every cycle ending while it exists.

- `addAsyncResetChannels(peers:)` creates the context if needed (even for no peers). A peer is reset when not pending,
  or when both pts are known and the pending one is higher (`currentPts > pts`); a reset writes the peer's
  `InvalidatedChannel` record (fire-and-forget), then runs a one-peer snapshot and `resetChannels`. Replacing a pending
  reset disposes it.
- `endDifferenceChain(events:)`: with a context, marks the chain ended, unions the events, checks completion, returns
  true; without one, false.
- `checkChannelOperationsCompletion()` waits for a context, the chain's end and every reset. With results it merges them
  sorted by `PeerId`, clears EVERY `InvalidatedChannel` record and replays `.unverifiedChannelReset` in one transaction
  (C1); on delivery it drops the context and calls `cycleEnded(events, true)` (`nil` events if the replay returned nil).
  Without results it drops the context and calls `cycleEnded(events, false)` synchronously.

The context is dropped only in those two places (`grep -n 'currentChannelOperationsContext = nil'`), so a cycle ending
between the replay transaction and its delivery replays the results again (Q9, open). Polls queued while a reset is
pending join the context and replay it once (`testPollsQueuedWhileAChannelResetIsPendingReplayItOnce`).

### Channel state

- Replay writes: `StateAdvance` keeps the LAST pts, `invalidatedPts`, `synchronizedUntilMessageId` per channel (not the
  max) and writes them unconditionally after the content (C7, replay half open).
- Other writers: `fetchChatListHole` and the reset create a missing `ChannelState` with the fetched pts and no
  `invalidatedPts`; on an existing state they move the pts only when it differs, raising `invalidatedPts` with it but
  never lowering it, and otherwise leave it alone (C7's write half, narrowed; the pts is still not monotonic;
  `testChannelWhosePtsMovesGetsInvalidatedPtsRaised`, `testPageNeverLowersAChannelsInvalidatedPts`,
  `testResetNeverLowersAChannelsInvalidatedPts`); `ManagedSynchronizePinnedChatsOperations.swift` and
  `ChatListFiltering.swift` create a `ChannelState` only when none exists; `resolveMissingPeerChatInfos` writes none.
- `invalidatedPts` is raised by `pollChannel`'s too-long arm, `resetChannels`, `fetchChatListHole` and the reset, and
  never lowered: replaying an `UpdateChannelInvalidationPts` older than the stored value keeps the stored one (M5b's
  decision 0, V-2, both paths; `HistorySafetyFixesTests`). It is read lazily by `HistoryViewStateValidation`: a visible Cloud message of a channel view whose
  `ChannelMessageStateVersionAttribute.pts` is below it (or absent) is revalidated in runs of at most 64, in a view of
  the main history, a thread or any single tag with a search filter (`historyViewRevalidates`: every shared-media tab;
  before phase C4j only the music and pinned tags; not live locations, which have no filter and are refetched while
  shown, a union of tags or a custom tag). The cost: a chat's first open after a gap asks one search per tab the profile
  warmup opens (seven) whose top posts hold one to validate, and later opens nothing (`TagTabRevalidationCostTests`)
  (`messages.getHistory(hash:)`, a tag request, or `getReplies`/`search` for a thread), missing ids checked with
  `channels.getMessages`. Only ids that check confirms gone are deleted: a failed check, or a channel it cannot ask,
  deletes nothing, and the posts stay below `invalidatedPts` for the next view (H-v, 2026-10-30, both paths; before,
  a flood wait during revalidation deleted every candidate). A batch's answer is written as a history fill's: no
  message deleted since its request went out (D2), none older than an edit received meanwhile, nothing at all when
  it is older than `FetchedAnswerAge` (`HistoryValidationSafetyTests`); a message that is stored takes the answer even
  when the record of recent deletions holds it (P5, owner: "Fix all three": a refused deletion's post stored again
  otherwise never got the pts that marks it valid, and the view asked for it for ever; truth small 211). A channel post a completed batch left to
  validate (a failed check, an answer too old) is asked again only after a backoff (`historyValidationRetryDelay`: 1 s,
  doubling, at most 60 s; the view's context keeps the record, which an opened view starts afresh), not at every
  emission of the view (M5's decision 0 as approved, the final review's M-3, both paths). A thread's batches are never
  sent again while their view lives. A tagged view's batch untags only the posts its confirmation finds gone or no
  longer tagged (M5b's decision 0, V-1, both paths: every left-out post was untagged before the confirmation, so a post
  the page's limit left out dropped out of the tagged list).
  - On the core path (M5b's decision 3) a channel view's batches go to the history machine instead
    (`AccountStateManager.showHistoryValidations`, by view; scheduled and quick-reply views stay as they are). Each batch
    is a `validation` want, ranked last, keyed by its peer, thread and space (the view's tag), so the views of a channel
    share its fill and its backoff (V-6); the entry asks downward from the batch's highest post to just below its lowest,
    `implicit` (the page justifies the whole run) and `validates`. A view keeps a batch it handed over while any of its posts is
    still to validate, and cuts only the posts no kept batch holds into new ones, as the old path never batches a post
    twice: cut afresh, a run that grew while scrolling shifted every boundary, and the machine, starting the key's next
    want as soon as a batch committed, asked again for the posts just validated (M5b's M-3,
    `testARunThatGrewWhileABatchWasInFlightAsksNoPostTwice`). The executors (`HistoryViewStateValidation.swift`,
    `syncCoreHistoryValidation*`) send the old path's request once, the stored posts' hash with it (`notModified` is a
    page holding them all); confirm the left-out posts with `channels.getMessages`, its error classified as a fill's; and
    commit in one transaction. A gap written since the request went out (an account or channel reset, or a hole added
    over the batch's run by any writer) writes nothing and is asked again after the backoff (`raced`, V-7); an answer
    too old to store writes nothing (`stale`); otherwise the answer is written as above, the posts the confirmation found
    still there are written from the confirmation's copies (the same filters) and stamped current (the channel's pts on
    them, V-4), on `notModified` every stored post of the batch, threads too (V-3); a post the server no longer has is
    deleted, whatever the view's tag, and one it returned without a tagged view's tag is untagged. It closes no hole. A failure backs
    off on the machine's timer, with no emission of the view needed (V-5). The Lean model's `validate` choice and
    `history_revalidated_reachable` (`Proofs/History/Revalidation.lean`) cover it (`LeanSyncCoreValidationTests`).
- `synchronizedUntilMessageId` (the channel's anchor) is set by in-order new channel messages, channelDifference
  messages, a too-long top message, `resetChannels`, a dialog that creates the channel's state (the chat-list fill, the
  account reset, the pinned-chats sync, a chat filter's peers: the dialog's top, F-1), and `fetchMessageHistoryHole`,
  which only raises an EXISTING state's value to the max fetched id when a plain `.everywhere` Cloud fill of a channel
  reaches the top. The prepass starts previous-state holes at `synchronizedUntilMessageId + 1`, and at 1 without one
  (rule 31).

### View polls and unjoined channels

`AccountViewTracker.polledChannel` keeps one `ChannelPollingContext` per channel; `wrappedMessageHistorySignal`
subscribes it for every CloudChannel view, so all views share one `keepPollingChannel` loop (first subscriber starts,
last stops it). `keepPollingChannel` is `pollChannelOnce(delayCompletion: true) |> restart |> delay(1.0)`: the first
poll starts 1 s after subscription; each cycle snapshots, polls, resolves, queues a `.replayPrebuilt` at `.last`, emits
`timeout ?? 30` and completes that long after. Its snapshot has `initialStoredMessages: Set()`, so every referenced
reply target is requested, stored or not. Each emitted timeout sets `isUpdated` for that long.

On every subscription of a CloudChannel view, the tracker first claims the stale period's hole on its queue: if the
polling context is not updated and `addedHoleWhileStale` is clear, it sets the flag (cleared when `isUpdated` becomes
true), whether or not the channel is listed. Then one transaction runs before the view starts: for a channel with no
chat-list index that is not hidden by a collapsed community, it resets the incoming read state to `idBased(1, 1, 1, 0)`
(`nonMemberChannelReadState` for a stored non-member channel, not a monoforum; invariant 30) and, if this
subscription claimed the hole, calls `resetPeerHoleManagement` and adds an `.everywhere` hole over
`1...Int32.max-1` (C9, narrowed). The view does not wait for the poll; the `addHoleIfNeeded` parameter is never read.

### Holes and history fills

`ManagedMessageHistoryHolesContext` runs at most one fill per (peer, thread, space), skips entries completed less than
20 s ago (`ManagedMessageHistoryHolesPause`) and re-evaluates its entries when such a pause ends, so a fill that closed
nothing starts again while a view still shows its hole (`ManagedHistoryHolesRestartTests`), forgets a peer's on
`resetPeer`, and disposes pending fills in `deinit` (`ManagedHistoryHolesTeardownTests`).
`fetchMessageHistoryHole` asks for `min(100, count)` through `historyFillRequestRetryingTransientErrors`: transient
errors retry without limit (an upward `getHistory` fill asks `max_id` end + 1, since `max_id` is exclusive and the range
it closes includes its end: a one-id hole `1 ... 1` under a top of 2 lost message 1; an around fill asks `min_id` 0,
since it closes over its anchor: `min_id` 1 lost the first post of a channel opened at it;
`HistoryFillRangeBoundsTests`); a definite answer (`TL_` text, CHANNEL_PRIVATE, other 4xx except `FLOOD_`) is logged and
closes nothing (Q15, fixed; `HistoryFillRequestErrorTests`). Channel fills stamp messages with the answer's pts and
never use confirm-before-delete (`historyFillReconciles` covers private chats and basic groups;
`testChannelFillIsUnchanged`). A fill stores and closes the hole in its first transaction and resolves reply targets,
emoji and stories in a follow-up started inside that transaction (master `51c8a7e596`, merged in 2026-10-24): it
registers the stored messages waiting for a missing reference in `PendingMessageReferences` (views draw skeletons for
them), and when it ends it releases them and rewrites them from their current rows so they redraw. Rich messages
with a custom emoji whose file is not stored are rewritten then too, without registering (their previews draw such an
emoji as its alt text, not a skeleton; `HistoryFillRichTextEmojiTests`). The follow-up's
answers are stored only while none is older than `FetchedAnswerAge.maximum` (otherwise it fetches again), and reply
targets deleted meanwhile are not stored. A forum or monoforum fill stores first too unless a fetched message's topic
info is neither stored nor in the answer (`forumFillStoresFirst`); then it resolves first, as before (C3, fixed;
`ForumHistoryFillTests`, `MonoforumHistoryFillTests`), and an answer's missing topics are stored with its messages
(`storeFetchedForumTopic`, `SyncResolve.swift`). Answers older than `FetchedAnswerAge.maximum` are not stored (a
confirmation is still applied) and close nothing.
`aroundHoleFillRange` lets a plain around fill close to the top when `offset_id_offset` matches the newer ids returned,
and close the whole history when the result holds the server's `count` of messages (`inexact` vetoes both; the bottom is
inferred in no other case; `AroundHoleFillRangeTests`); `peerCanHaveForumThreads` keeps plain channels from asking for
threads.

A fill confirms the stored messages its answer leaves out of the range it closes (`HistoryFillReconciliation.swift`)
only where `historyFillReconciles` holds: a private chat or basic group (Saved Messages included), the Cloud namespace,
its own history or a thread of it (a Saved Messages sublist, a bot forum's topic, and a bot forum's whole chat: since
2026-12-14, C4b.1's P4c; before, such a fill left a message deleted in an account reset's gap shown, which the history
model's G forbids), `.everywhere` or a tag other than `.liveLocation` (never a custom tag). In the
transaction that parses the answer, `historyFillReconciliation` reads the stored ids of `filledRange` nearest the edge
the fill started from (by id, or from the tag's date-ordered index in a tag fill; a thread's fill from the thread's
date-ordered index, or the thread's for the tag, `messageIndicesInThread`), and each one the answer lacks is a
candidate. `historyFillConfirmationPlan` takes at most `historyFillConfirmationLimit` (200) of them, nearest the edge
first; with more, the fill closes only `closedRange`, cut just before the nearest left-over on each side (it always
holds the edge), and makes the rest of `filledRange` a hole for the next fill, also where it was none: an earlier
fill can have closed part of it over messages since deleted (one held across a cleared history and an account reset).
The same transaction reads the `stableVersion` of each
batch candidate and of each answer message already stored. With candidates, nothing is stored and no hole closes until
`confirmStoredMessages` answers (through the fill's own source, so a preload fill confirms through its download
session); a fill disposed meanwhile writes nothing. Then one transaction stores the answer without the messages deleted
recently (`fetchedMessagesWithoutRecentDeletions`) or written again since they were read (`historyFillAnswerToStore`),
applies the confirmation and removes the hole over `closedRange`, then opens it again over each candidate answered as
gone but written again since, which stays stored (`testClearedHistoryIsConfirmedTwoHundredAtATime`,
`testAroundFillClosesAroundItsAnchor`, `testCancelledFillWritesNothing`,
`testAnswerMessageDeletedOrEditedDuringTheConfirmationKeepsTheNewerWrite`,
`testCandidateWrittenDuringTheConfirmationIsLeftAloneUnderAHole`).

### Container order

The push path's merge order comes from containers: `pollChannelSignals` follows `channelRecovery.channelIds` (a `Set`
from dictionary keys and a set), `combineLatest` over an array emits in index order, and the merge loop applies
`merge(_:)` in that order; the same order sets the inline reset's peer list (`UpdateInterpreter.init` inserts the
explicit polls in the iteration order of another Set, `initialState.channelsToPollExplicitely`). `merge(_:)` depends on
it: operations from `branchOperationIndex` append in merge order, `peers` and `apiChats` keep the LAST branch's copy,
`resetForumTopicLists` and `updatedOutgoingUniqueMessageIds` the FIRST, `answerForumTopics` the LAST. `branch()` starts
with empty alerts, web-view results and pre-cached resources, so merging does not repeat the parent's (R2, fixed;
`BranchMergeTests`, `testAlertInABatchThatPollsAChannelIsDeliveredOnce`), and with the parent's `answerForumTopics`,
since its operations start with the parent's (`AnswerForumTopicsTests`). The asynchronous reset merges in `PeerId` order and does not
depend on dictionary order.

## Read state

Postbox keeps one queued read-state operation per chat (`MessageHistorySynchronizeReadStateTable`): `Push(thenSync)`
after a local read or an unread mark, `Validate` after an inconsistency. `managedSynchronizePeerReadStates`
(`ManagedSynchronizePeerReadStates.swift`; app only, `AccountTaskManager`) runs one per chat, all chats at once, through
`synchronizePeerReadState` (`SynchronizePeerReadState.swift`). An operation that fails (`.retry`) runs again after the
account's backoff, 200 ms per failure in a row, at most 5 s (`readStateRetryDelay`), the chat busy meanwhile with a
newer operation waiting as pending (M6's R-4: it ran again at once, a tight loop of two requests while the server
stayed behind). A chat whose stored peer cannot be named (`apiInputPeer` nil: a `userEmpty` user, a channel without an
access hash) fails before any request, so the backoff alone paces it, and its operation runs again at the next retry
after the peer can be named. On the core path the read state's machine runs these operations (M6a, "The core path"
below).

- **Push** sends `messages.readHistory` or `channels.readHistory`, then `messages.markDialogUnread` for a chat marked
  unread. A transient error is asked again with the account's backoff (200 ms per failure, at most 5 s:
  `readStateRequestRetryingTransientErrors`); a definite answer (`historyFillRequestErrorIsDefinite`) ends the push,
  logged with its reason (M6's R-1: every error was swallowed). The verify step confirms the operation only when the
  count is unchanged and the pushed mark covers the local one with the same unread mark
  (`pushedReadStateCoversLocalMark`); a read since (over outgoing messages it keeps the count) runs the operation
  again with the newer mark. A secret chat's `readEncryptedHistory` still drops its error.
- **Validate** sends `messages.getHistory(limit 1)`, then `messages.getPeerDialogs`, and applies the dialog's read state
  through a custom operation. Both requests ask a transient error again with the same backoff and end the validation on
  a definite answer, logged (M6's R-5: a `getHistory` error confirmed the operation without validating, and
  `getPeerDialogs` went through `retryRequest`, which asked even CHANNEL_PRIVATE again for ever). A chat that is not
  stored ends its operation, logged, for a push as for a validation (it waited for the peer for ever:
  `loadedPeerWithId`). A dialog behind the local mark keeps the mark and queues its push, below (it asked to be run
  again at once, and found the server behind again).
- **Every writer of the server's read state keeps a local incoming mark that is ahead of it**
  (`localReadMarkIsAheadOfServer`: the server's mark lower and something still unread there), with the local count and
  unread mark, and keeps its push queued or queues one (`ServerReadStateWrite.swift`:
  `resetIncomingReadStatesKeepingLocalMarks`, `readStateKeepingLocalMark`; Postbox's
  `getIncomingReadStateSynchronizationOperation` and `setNeedsIncomingReadStatePush`). `resetIncomingReadStates` alone
  clears the chat's queued operation: the replay (`.ResetReadState`, and `.ResetIncomingReadState` with a matching pts)
  kept the mark but queued a validation the reset then cleared (M6's R-2), and the account reset, a chat-list page, the
  pinned sync, chat filters' dialogs and the view tracker overwrote the mark and erased its push (R-3). A push already
  queued keeps its `thenSync`; a queued validation runs after the push, except from validation itself. On either path
  a push queued with `thenSync` is followed by a validation once it commits, also when the chat has no read state stored
  to push (the core path's commit queues the validation: `syncCoreReadStateCommit`,
  `testAPushQueuedToSyncAfterItIsValidatedOnceItCommits`, `testAPushWithNothingToPushQueuedToSyncAfterItIsValidated`); a
  chat that keeps no read state (a non-member channel's, a secret chat's) is settled.
- **Every writer of a topic's whole record from a server answer keeps a local read that is ahead of it**
  (`messageHistoryThreadDataKeepingLocalRead`, `ForumChannels.swift`: the stored incoming read id, unread count and
  unread mark when the stored record has read further; everything else the server's): the topic-list pages and the
  channel's topic reset (`applyLoadMessageHistoryThreadsResults`, both paths; the core path's pages merge through
  `mergedMessageHistoryThreadData`, which uses it), `.ResetForumTopic` (`applyResetForumTopic`), the fetched topics and
  monoforum dialogs (`storeFetchedForumTopic`, `storeFetchedForumThreads`), the chat-list page's thread infos
  (`writeFetchedChatListPage`) and the account reset (which clears the records of a forum it moves first, so it reads
  them before). The account reset keeps the stored records of a forum whose stored pts is at or past its answer's (its
  pts has seen every topic change that carries one) and never writes the answer's over them; a topic without a record
  takes the answer's. A topic's read made elsewhere arrives without a pts, on the account's stream the gap skipped, so
  each kept topic is refetched in the background (`addPendingForumThreadInfos(refresh: true)`, `getForumTopicsByID`
  retried until answered by `managedForumThreadInfoRetries`, on the core path by the reference follow-ups' machine,
  `SyncCoreRefs`; the server's record written over the kept one, a local read ahead of it kept; a pending item settled
  by its thread, a request asking at most 100 threads of a peer)
  (`testAnAccountResetKeepsTheTopicsOfAForumPastItsAnswer`, `…AtItsAnswer`,
  `testAnAccountResetRefreshesTheTopicsOfAForumItKeeps`, `testAnAccountResetClearsTheTopicsOfAForumItMoves`; owner,
  2026-11-23: "Keep when at or past", "Keep + refresh"). The
  channel's topic reset replaced the record with the server's read while the chat's push of the local read was still
  queued, so the topic stayed unread for good once the push landed (M6's forum-topic read fixes; truth seeds core small
  115, 163, 188, 249, large 42).
- **A local read of a forum chat reads each topic only as far as the chat's read** (`_internal_applyMaxReadIndexInteractively`,
  when the chat's count is 0 after it): a topic whose top is at or below the chat's read mark is read up to its top, one
  above it up to its last stored message at or below the mark (as the server reads a topic), its count lowered by its
  messages read. It read every topic up to its top, beyond what the
  chat's push sends, so a topic showed read locally and stayed unread on the server for good (M6's forum-topic read
  fixes; truth seeds old small 206, 243).
- **Thread reads** (a forum topic, a comment thread, a monoforum's saved dialog: `messages.readDiscussion`,
  `messages.readSavedHistory`) are queued in the transaction that moves the thread's local mark, in the preferences
  entry `PreferencesKeys.pendingThreadReads` (one item per chat and thread, the highest mark kept:
  `addPendingThreadRead`), and `managedThreadReadPushes` (`PendingThreadReads.swift`; app only, `AccountTaskManager`,
  beside the manager) pushes each until the server has it: one push per thread, replaced when the mark moves, a
  transient error asked again with the backoff, a definite answer or a chat that cannot be named dropping it, logged;
  only the mark sent leaves the queue. They were sent once and forgotten (M6's R-6). A comment thread's revalidation
  (`getDiscussionMessage`) waits until its queued read has gone (`pendingThreadReadPushed`). A thread's unread mark
  (`markDialogUnread` with a parent peer) is still sent once.

Pinned: `ReadStateFixesTests`.

## Unread counters

The unread mention, reaction and poll-vote counters live in Postbox's own index (`MessageCountersIndex`, its rules in
`submodules/Postbox/CLAUDE.md`); the design is `docs/superpowers/specs/2026-11-10-unread-counters-design.md`. No message
tag stands for them (bits 5, 11 and 15 of `MessageTags` are retired; a database from before is converted once at the
main app's open, never an extension's, `MessageCounterConversion.swift`, into the keys the chat or thread keeps). A key is a chat, a thread or none, and a kind. Every cloud chat keeps chat keys, a
forum topic thread keys of every kind, a monoforum thread reaction keys; secret chats, Saved Messages' threads and
ordinary reply threads keep none (`serverMessageCounterKinds`, `Sources/State/MessageCounterWrites.swift`). The message
table moves the keys on every store, update and removal, a message's kinds coming from the seed's `messageCounterKinds`
(`MessageCounterMembership.swift`: a mention read here and not acknowledged yet is pending, no member). The rest is
TelegramCore's, the same on both paths:

- **Server counts** (`writeServerMessageCounters`). A reset (the account reset and first launch, a too-long answer, a
  channel's `getPeerDialogs` reset, a missing chat's resolution, a topic reset, a forum's topic list fetched again after
  its too-long answer) sets the key to the answer: one hole up to its top message, the count, confirmed, the top an
  answer id. The account reset also unconfirms every key it does not write (a chat beyond its page, a topic its dialogs
  do not carry: `Transaction.unconfirmMessageCounters(except:)`), as the gap's skipped updates may have changed it; each
  is asked when it comes on screen. A page (a dialogs page, chat-folder dialogs, a topic page or fetched topic, a confirmation) confirms an equal
  key and resets any other. A key with a local read the server has not acknowledged (a pending read of one message, a
  queued read-all of its kind in the chat) takes neither and is unconfirmed (`messageCounterHasPendingLocalRead`). A
  chat-list or topic page reads `Transaction.messageCounterChangeMark()` when its request goes out and takes nothing
  from a key changed since (unconfirmed instead): its count may predate the change. The replayed writers (a too-long
  answer, a `getPeerDialogs` reset, a missing chat's resolution) queue `.ResetMessageCounters`, which carries every
  message of the chat the answer held. Postbox lets a reset's answer stored again in its transaction move the
  membership, not the count.
- **Updates about messages that are not stored** move by id, in the chat's key and the topic's
  (`updateUnstoredMessageCounters`): a channel's read of contents clears all three kinds, a reaction update sets the
  reaction kind, a poll update (which names its message) the vote kind; min reactions and min poll results say nothing.
  The common box's read of contents names no chat: an id that is not stored is dropped, and forgets the keys that could
  count it (below).
- **A read here not acknowledged keeps its message out** (unread counters plan 5): while a read of a message here is
  pending (`consumeUnseenPersonalMessage` for mentions, `readReactionOrPollVote` for reactions and votes: Postbox's
  `SeedConfiguration.messageCounterPendingReads`), a stored copy that counts it (a server copy from before the server
  had the read: a push's, a history fill's, an edit's) is kept out of the kinds the read covers, by Postbox's message
  table. A reaction or vote new since the read would be hidden too, so the message's keys of those kinds (its chat's and
  its thread's) are unconfirmed, asked again once the read is acknowledged, and their version moves (an answer taken
  before is raced). A reaction or poll update of such a message also keeps the message's own attribute seen
  (`messageCounterKeptOut`, which unconfirms the same way); a counter fill leaves its id out of the page's members.
  Whatever stores such a copy, it is stored as the read left the message (`messageCounterKeptOutVersion`: the mention
  consumed pending, the reactions seen, the poll's votes seen). A copy the server sent after it had the read (a
  reaction new since) cannot be told from one sent before: it is kept out too, and the key, unconfirmed, is asked again
  whenever it is on screen.
- **What the client cannot vouch for, it forgets** (`forgetMessageCounter`, `MessageCounterWrites.swift`): a confirmed
  key means exact, so a key whose count may take a change the client cannot place is reset to one hole up to the
  chat's top (the highest hole bound, member or stored message), its count kept, unconfirmed, and asked again while on
  screen. A key with a local read pending or a read-all queued is forgotten too: its count already leaves the read out,
  the read's guards do not rest on what the key knows, and the read-all's commit finds the version moved and leaves it
  unconfirmed, asked again after. The reasons (`MessageCounterForgetReason`):
  - `unattributed`: a delete or read of contents by global id of a message not stored here forgets every private
    chat's and basic group's key that could count it, one counting more than it knows or knowing an unstored member
    (`forgetMessageCountersOfUnattributedIds`, from the replay's `applyDeleteMessagesWithGlobalIds` and
    `applyReadMessageContents`; `Transaction.getMessageCounterKeys(where:)`).
  - `channelTooLong`: an `updateChannelTooLong` forgets every key of its channel, its threads' too, logged as one line
    (`forgetChannelMessageCountersOnTooLong`): the server could not deliver all of the channel's updates, those without
    a pts too, and neither its difference nor its reset carries those (the owner, 2026-11-24). In the write of the
    batch or difference that carried it (the interpretation's `ForgetChannelMessageCounters`: both paths' differences,
    the old path's pushes) and, for the core path's pushes, in the transaction that reads the push's channels
    (`syncCoreClassifyChannelPush`). A session reset forgets nothing (until 2026-11-24 it forgot every channel key): a
    channel whose updates it lost is named too long, and the account difference carries the account's (the owner,
    2026-11-14).
  - `olderThanServerWrite`: a channel's answer above the channel's stored pts (a confirmation, a fill, a chat-list,
    chat-folder or topic page, a fetched topic; `messageCounterAheadPts`) counts updates the store has not applied. It is written as any other and
    noted in memory with the key's version as its transaction commits (`Transaction.noteMessageCounterWriteAhead`); at
    the end of every replay a noted key whose version moved before the channel's stored pts reached the answer's is
    forgotten (`forgetMessageCountersMovedBeforeCatchingUp`): by pts order the change came from an update the answer
    already counted, or one without a pts of unknown age. A note whose channel caught up goes, and so does one a later
    write not ahead replaces (a reset at the store's pts). Waiting for the store
    instead never ends for a channel nobody polls, whose stored pts can lag indefinitely.
  - `afterClear`: a clear (a read-all's acknowledgement, one message's read acknowledged:
    `confirmMessageCounterReadAll`, `acknowledgeMessageCounterRead`) is noted in memory with the key's version
    (`Transaction.noteMessageCounterClear`); a key whose version moves within 30 s of it (`messageCounterClearWindow`,
    on the uptime clock) is forgotten at the end of the replay that moved it (`forgetMessageCountersMovedAfterClears`):
    an update the server sent before it had the read may land after it. Every chat's keys.
  - `batchOrder`: one batch giving a message's counter state both with a pts and without
    (`messageCounterStateBothWays`, `UpdateInterpreter.swift`) forgets that message's chat and thread keys
    (`.ForgetMessageCounters`): the replay applies pts updates before date groups, so their order is lost. A
    `differenceSlice` forgets the keys of every message its updates without a pts give counter state
    (`messageCounterStateWithoutPts`), with a pts in the slice or not: they carry the server's state when it answered,
    newer than the chain's later pts updates, which the client applies after them (truth seed 26 of the large world with
    `TRUTH_DORMANT` and `TRUTH_FOLDERS`: a reaction the first slice carried, taken out by the next slice's older read of
    contents; `testASliceGivingAMessageCounterStateWithoutAPtsForgetsItsKeys`). Forgotten in the slice's own write, so a
    kill before the next slice loses nothing.
  - `answerBehindTheStore`: the `differenceTooLong` reset's answer older than what is stored (a chat keeping messages
    above its top, every listed private chat and basic group with the account past the reset's pts, every listed channel
    past its answer's pts: the reset's `recheckedChats`) forgets every key of that chat, its threads' too, after the
    reset wrote them: a message kept above the answer's top, which the answer's write left a known non-member, is then
    unknown, so the re-ask counts it and a read of it moves the key
    (`testAnAccountResetForgetsTheCounterKeysOfAChatKeepingAMessageAboveItsTop`, `…OfAChannelKeepingAPostAboveItsTop`;
    owner, 2026-11-23).
  Each forget costs a request while its key is on screen (the confirmation's backoff); a busy chat's reactions within
  30 s of a read keep it asking.
- **Reads here** decide from the messages' attributes: the history's read marking, `markMentionsSeenInteractively`, the
  reactions' and votes' reads. **Read-all** (`MessageCounterReadAll.swift`) reads the key's known stored members, zeroes
  the key, unconfirmed, and queues its server read with the key's version when the key counted any, was unconfirmed or
  had no stats (decided before anything is read); the acknowledgement confirms the key only if its version is
  unchanged (`confirmMessageCounterReadAll`). A read-all queued as far as an earlier one still takes its place when it
  left the key at another version (the key moved between them), so the acknowledgement can confirm it. Every acknowledgement of a read here (a read-all's, one message's in the
  pending-read loops: `acknowledgeMessageCounterRead`) moves the keys' versions (`touchMessageCounter`): an answer the
  server gave before it had the read, written after the acknowledgement ended the pending-read guard, takes nothing and
  the key is asked again. A read-all's moves the keys its local read moved too: a thread's the chat's key of its kind,
  a chat's every thread key of its kind (`confirmMessageCounterReadAll`). A chat's read-all zeroes its thread keys too; any thread's unconfirms the
  chat's. The mentions' read-all is sent as `messages.readMentions` with the topic; a channel's `affectedHistory` pts goes
  to the channel (`messageCounterReadAllRequest`, `messageCounterReadAllPtsGroup`, both paths). The old path's loops
  send and acknowledge it themselves, the core path's counters machine (above).
- **Fills** (`fillMessageCounterHole`, `TelegramEngine/Messages/MessageCounterFill.swift`): one `getUnread*` page of
  the key's lowest hole from its bottom (its oldest, `add_offset` −limit: the next unseen is the lowest member), stored
  as a history fill's (`withResolvedAssociatedMessages`: a forum's unknown topics first); its ids are the members over
  what it covers (the whole hole for a short page, from the hole's bottom up to its highest id of the key for a full
  one, nothing for a full one with no id of the key); its count (`messages.messagesSlice.count`: the chat's or topic's
  total unread of the kind, whatever the page's bounds) confirms only when no hole of the key is left after it
  (plan 5: with one left, the server's count already counts a push in flight on an id the index knows outside the
  range, which would count again when applied), else the key keeps its count, which its next confirmation sets (the
  page's messages stored in its hole unconfirm it when they count); a page that raced a change of the key (a
  resolve that stores a topic's top message in the hole included) is asked again, 200 ms later per page that raced in a
  row, at most 5 s (`messageCounterRaceBackoff`, both paths). Under a read-all queued here the page
  takes and stores nothing (its messages, unseen as the server had them before it read all, would count again).
- **The executors** (`State/MessageCounterExecutors.swift`) are a request half and a write half each, shared by both
  paths: a confirmation of chat keys or of one forum's topic keys (`requestMessageCounterConfirmation`,
  `writeMessageCounterConfirmation`, which returns the keys to ask again: raced, or left unconfirmed by a pending read)
  and a fill (`requestMessageCounterFill`, `writeMessageCounterFill`). The old path retries transient errors until a
  definite answer (`MessageCounterSend.retrying`); the core path sends once (`.once`).
- **On screen** (`MessageCounterScreens`, between `AccountViewTracker` and `routeVisibleMessageCounters`, both paths): a
  screen context's keys (`updateVisibleMessageCounters`: the chat list's visible rows, the open chat or forum topic)
  count while the context is shown (`updateMessageCounterContextShown`: a chat list while its node is in a window, which
  a pushed screen, another tab or a replacing sheet takes it out of; a chat between viewDidAppear and viewDidDisappear;
  a context starts hidden, so one that never appears asks nothing) and the app is in the foreground
  (`Account.applicationInForeground`, ignored until it first reports true: extensions never set it). A context comes on
  screen once it has stayed 1 s and leaves once it has been away 1.5 s (longer, so a screen replacing another, a pushed
  chat over its list, routes the keys they share before the other's leave), so a screen back for less (a cancelled back
  swipe) or away for less asks nothing; keys a shown screen changes (a scroll) go at once. The ask only corrects a count the
  screen already shows, so its delay is not seen. A deallocated screen ends its context (`endMessageCounterContext`).
  A show while the connection is down (`Network.connectionStatus` neither online nor updating) is asked when it is back,
  and counts as asked then. When a getDifference cycle ends (`isUpdating` true→false: a gap, a session reset, an account
  reset; never on a timer) and a context on screen was asked more than 5 s before it began, every context on screen is
  hidden and shown again, so every key on screen is asked again on both paths, in one batch: pushes without a pts lost
  in the break are repaired. When every context on screen came during the cycle or just before it (a foreground, a
  connection back), it was asked after the break already. A key a confirmation cannot address (a chat with no stored
  peer, a topic of a peer that is no forum or a monoforum) ends as a definite error's keys do: neither path asks it
  until it comes on screen again.
- **The drift log**: a confirmation's answer that contradicts a confirmed key (no read pending) is logged as
  `MessageCounterDrift` with the answer's pts and the store's (`messageCounterDrift`, read before the answer's top
  messages are stored): drift the index did not see, unless the answer is ahead of the store (a pts-carrying update
  still on its way). Every forget is logged beside it as `MessageCounterForget` with its key, reason and count: how
  often each reason fires is the rules' request cost, and a drift logged is one no rule saw (Open issues, "confirmed
  means exact: what is left").
- **Confirmation** (the old path's `MessageCounterConfirmations`; the core path's counters machine, "The core path"
  above), fed by `MessageCounterScreens` (`routeVisibleMessageCounters`); the jump's fill likewise (`_internal_nextUnseenMessage` with the state
  manager: the machine's `fillMessageCounter` on the core path): a key that comes on screen is asked (`messages.getPeerDialogs` in
  batches of 100 chats, `messages.getForumTopicsByID` per forum) and written as a page, unless its version moved while
  the request was in flight. Keys coming on screen are asked together once none has come for 0.3 s (at most 1 s after
  the first): a fling past a row asks nothing for it. While on screen, a key with stats that is or becomes unconfirmed is asked again after 1, 2,
  4, 8, 16, then every 30 s; the steps start again once it has stayed confirmed for 30 s. A batch answered with a
  definite error is asked again in halves down to one chat, whose error ends its keys until they come on screen again. A
  forum's topics are asked before its chat. A chat or topic the answer does not list has nothing unseen (0, no hole).
  Monoforum thread keys are not asked.
- **The UI reads the index**: the chat list's and topic list's badges (`chatListMessageCounterSummaryComponents`, the
  thread index's `counterKinds`), a folder's unread-or-mention test (`ChatListFilterPredicate.messageCounterKind`, re-checked
  on a stats change alone), the chat screen's buttons (`_internal_unseenMessageCounterCounts`) and jumps
  (`_internal_nextUnseenMessage`: the lowest member once no hole lies below it, else a fill first; none for a key that
  counts nothing), both of the kinds the chat or thread keeps only (an ordinary reply thread shows none). No pending
  read is subtracted: the key has already let it go.
- Every request retries transient errors until a definite answer.
- **What is proved** (the Lean counters world, `Model/CounterWorld.lean`, and its theorems, `Proofs/Counters/`; unread
  counters plans 3 and 4), in every reachable world: every key's index keeps its invariants
  (`counters_consistent_always`); while no read-all is stored, every id a key's index knows and that is not exempt
  (excused, in flight, read locally) is a member exactly when the server counts it (`counters_agree_always`); a
  confirmed key with nothing exempt and no read-all stored counts exactly the server's ids (`counters_confirmed_exact`;
  with an id excused it can be wrong while confirmed: the model does not take the forget rules yet, Open issues,
  "confirmed means exact: what is left");
  and from every reachable world quiescent steps reach a synced world with nothing of the counters' in flight, where
  every key on screen is confirmed and, with nothing excused, counts exactly the server's ids
  (`counters_visible_confirmed`). What they excuse is named in the world's ghost `excused` (Open issues, "two drifts").
  A `member` push of an id read here and not yet acknowledged is kept out and unconfirms the key, as Swift does; it
  excuses nothing (the acknowledgement clears the id on the server).
  An excuse is learned only by a reset, or a fill of its id, whose answer saw the id's latest event; an equal-count
  confirmation keeps it, so a key whose writes since a lost push were all equal counts stays confirmed but is not
  claimed exact. Their scope: the keys are independent (Swift's read-all of a chat zeroes its threads' keys and a
  thread's unconfirms the chat's; the world writes per key), and a repeated read-all at one version is one request. The
  world's keys have one hole and its fill pages no limit: a page that leaves a hole, which takes no count in Swift, is
  outside it.

Pinned: `MessageCounterWritesTests`, `MessageCounterEventsTests`, `MessageCounterReadsTests`, `MessageCounterFillTests`,
`MessageCounterConfirmationTests`, `MessageCounterChatListTests`, `MessageCounterNextUnseenTests`; Postbox's
`ChatListViewCounterTests`, `MessageCounterConversionTests`. The truth server (`TruthShape.counters`, on in the long
runs unless `TRUTH_COUNTERS=0`) draws mentions, reactions, poll votes and reads of contents made elsewhere, reads of
one message and read-alls made here, and jumps to a chat's or topic's next unseen message (`jumpToUnseen`, filled from
its `getUnread*` pages, plan 3); it answers real counts. At the end, with every request answered, it first judges each
confirmed key as the session left it (`counterDrifted`, `judgeCountersBeforeConfirmation`), except on a chat whose
counts the app may rightly not have: a counter event's push still pending, a local change in its operation logs, a
deletion or clear the server refused, a delete or read of contents by global id of an id the app never stored (the
owner's ruling: such an id names no chat, and is dropped), pushes a swap fault reordered or a counter event made while
its message's own push was still on its way (its older copy, stored after the event, takes it back: a stale push, as
the Lean world excuses it), or, without `differenceCarries`, a counter event with no pts since a dialog told the counts. Then it
confirms every chat's and topic's key and judges them (`counterWrong`, `counterUnconfirmed`), their invariants
(`counterInvariant`) and their known members outside holes against its unseen messages (`counterMembersWrong`).
`TRUTH_COUNTER_TRACE=1` prints, after every step, each reaction and poll-vote key whose app or server side changed.

## Operation logs

The local changes the server has to learn about outside a message send (pins, archive, drafts, deletions, stickers and
GIFs, chat folders, mention, reaction and poll-vote reads, viewed stories, the app log) are queued as Postbox operation
log entries (`OperationLogTags`, `SyncCore_Namespaces.swift`), each tag with its own loop (`Managed*Operations.swift`,
most started in `AccountTaskManager`, after the first update on the old path and at the account's launch on the core
path; deletions, viewed stories, peer stories and drafts also in
the share extension and Siri). A loop takes the oldest entry of a peer (or of the global queue), sends it, and removes it
when its request ends. On the core path the outbox's machine runs the main app's loops (M6b, "The core path" above).
M6's decision 0 fixed on both paths:

- **"Mark all read" of reactions and poll votes is per thread** (`addSynchronizeMarkAllUnseenReactionsOperation`,
  `addSynchronizeMarkAllUnseenPollVotesOperation`): the adder keeps the highest mark of each thread and replaces only the
  same thread's queued entry (M6's O-1: it removed the chat's oldest entry whatever its thread, so another thread's
  mark-read was lost). The mentions' adder has no thread and keeps one entry per chat.
- **The pinned saved chats' sync backs off instead of hanging**: `messages.getPinnedSavedDialogs` goes through
  `requestRetryingTransientErrorsEndingOnDefiniteAnswer` (`ReadStateRequestRetry.swift`, the read state's retry with a
  log tag: a transient error asked again after 200 ms per failure, at most 5 s; a definite answer logged and nil), and a
  definite answer ends the operation (M6's O-2: any error hung the loop for good, `.never()`). Its answer is applied
  since the truth-server plan's decision 7 (owner, 2026-11-03: "Fix the loop, both paths (Recommended)", an approved
  old-path change): the server's order merged three-way against the entry's base (`mergedPinnedItemIds`, the root
  list's), written to the account's pinned threads, and a local change since the base sent as
  `messages.reorderPinnedSavedDialogs`; the dialogs' top messages are not stored. A pin, unpin or reorder here
  (`_internal_setSavedChatsPinnedThreads`) is stored and queues the entry, its base the order before, and the sync sends
  it (its direct call, the app's whole list with `force`, is gone: a failed one left the change unsent, and one sent
  before the app was told a pin made elsewhere unpinned that chat on the server; a recommended option taken under the
  owner's standing instruction of 2026-11-05); a saved chats page's pinned flags and a pushed order (`setServerSavedChatsPinnedThreads`) keep a queued
  local change and move the entry's base, as the root list's writers do (M6b, "keep local, re-base"). The answer was
  thrown away (`let _ = dialogs`): an order pinned elsewhere whose push was lost never reached the app, and a failed
  direct call left the local change unsent.
- **The viewed-stories and peer-stories loops start an entry once**: their helpers keep the running entry of each peer
  by its merged index and start an entry only when it is not the one running; a newer entry of the peer (a higher viewed
  story) disposes the old run and replaces it (M6's O-3: `replace` was always true, so every view emission started every
  entry again and overwrote the old run without disposing it, duplicate requests and runs that outlived the loop).
- **Chat folders move their stored base only with the calls that succeeded** (`managedChatListFilters`,
  `ChatListFiltering.swift`): the sync merges the local folders three-way against the stored base (`remoteFilters`,
  `remoteDisplayTags`) and the server's, sends the deletions, updates, reorder and tags toggle, and then stores as the
  base what the server has after the calls that were answered (`chatListFiltersKnownToServer`: a refused deletion keeps
  the server's folder, a refused update its version, a refused reorder its order, a refused toggle its setting), so the
  next sync sends a refused change again. It stored the merged result whatever the calls answered (M6's O-4), so the
  next sync found nothing to send. With every call answered the base is the merged result, as before. **The merge is
  three-way per folder and for the order** (both paths, an approved old-path change; the owner, 2026-11-04, on the truth
  server's chat folders: "Three-way merge (Recommended)"): a folder whose local copy is the base's takes the server's,
  so only the folders the app changed are sent; the order is the app's only when the app reordered (its order is not
  the base's, of the folders it still has, followed by the folders it made), otherwise the server's, the folders only the app has after
  it. It merged against the server alone: any local change sent the app's stale copy of every folder and order changed
  on another device. A folder deleted on either side while the other changed it stays deleted (`remotelyRemoved`, and
  the app's own deletion; the owner, 2026-11-04: "Deletion wins (Recommended)"). **A pushed folder or order moves the
  base for what it carries only** (`applyUpdateChatListFilter`, `applyUpdateChatListFilterOrder`,
  `StateReplay+ChatList.swift`; the owner, 2026-11-04: "Base per pushed item (Recommended)"): the app's copy takes the
  push unless the app changed it and has not sent it ("App's folder wins (Recommended)"), the app's order unless it
  reordered and has not sent it, a pushed deletion removes both. It set the base to the whole local list, so an unsent
  local change (a new folder, an edit, a deletion, a reorder) was taken for the server's and dropped by the next sync.
  **Each answered call of the sync moves the base at once** (a transaction after each answered deletion, update and
  reorder; the owner, 2026-11-04: "Store per answer (Recommended)"), the sync's last transaction then storing the base
  from every answer as before: it moved only there, so an app killed in between forgot what the server had answered (a
  folder deleted elsewhere meanwhile was then sent again as new, a local deletion undone). The getDialogFilters answer
  moves it first (the owner, 2026-11-04: "Store at answer (Recommended)"): every folder the merge keeps as the server has
  it takes the server's copy, one the server no longer has and the merge drops leaves, and the base takes the server's
  order when the merge keeps it, and the local folders take the merge in the same write (as the last write applies it),
  so a sync stopped after it leaves base and local agreeing; otherwise a kill before the last write left a stale copy,
  and a later change back to it read as no change. **The sync's writes apply
  its merge onto the local folders as they are then** (`chatListFiltersMergedOntoCurrent`; the owner, 2026-11-04:
  "Merge onto current (Recommended)"): a folder or the order the app changed while the sync was out stays the app's,
  and the sync that change queued sends it. They stored the merge made from the folders as read, over the change (the
  loops cancel a running sync when a change queues another, but one whose answer had just arrived still wrote).
- **A sync that stores the server's sticker sets moves every pending sync's base** (`moveSynchronizeInstalledStickerPacksBase`,
  both paths; the truth server's stickers, smoke seed 5; owner, 2026-11-04: "Move base at store (Recommended)"): when
  the installed sets' sync writes the server's sets (or, after its calls, the merge it sent), each pending entry of that
  kind takes them as its `previousPacks`. A local change made after the store merges into a still pending entry and
  keeps its base; with the base from before the store, the next sync read the app's sets as added here and a set the
  user uninstalled as added on the server, and put it back. The entries' indices stay, so neither path's loop takes them
  for new ones. Each answered call goes onto that base at once too (`noteSynchronizeInstalledStickerPacksAnswer`; core
  11, 13, 99, 260; owner, 2026-11-04: "Store per answer (Recommended)"): an installed set first, an uninstalled or
  archived one (and the sets the server archived to make room) out, a reorder's sets first in its order. A sync whose
  calls landed but that a newer entry replaced before its store (the core outbox cancels it, the old path's loop
  disposes it) left the base without them, and a local uninstall measured against it read as no change. A merging sync's
  `getAllStickers` (or emoji) answer goes onto it too (core 11, 13, 99, 198; owner, 2026-11-04: "Store at answer
  (Recommended)"): the base takes the server's sets that the app or the base already had, in the server's order, so a
  set the app installed whose call landed without its answer is known to both. A set installed elsewhere is not taken
  in, and the app's sets are not moved at the answer: a sync stopped right after it reads the difference as before (the
  folders' lesson, 1b318b389e, where moving the base alone made a set made elsewhere read as deleted here). A sync that
  finds the app's sets as its base (nothing changed here) leaves the base to its store, and an `allStickersNotModified`
  answer (the app's own copy) is no word of the server's. On the core path a newer entry of the installed sets no longer
  cancels the running sync (`Outbox/Boundary.lean`, `cancelRunning := false` for the three tags; core 198, 13; owner,
  2026-11-04: "Don't cancel sent syncs (Recommended)"): an install the server applied while its answer was out, then
  undone here before the next answer, was in neither the app's sets nor the base and read as installed elsewhere. The
  old path's loop still cancels it, as it did. On both paths a sync that finds the app's sets changed while it was out
  runs again from a fresh read of them and of the entry's current base (owner, 2026-11-05: "Fresh re-read, both
  (Recommended)"): restarting from its first read found the change again and again (the old path asked
  `getAllStickers` for ever when a writer that queues no entry moved the sets: a pushed order, a pushed new set, a sent
  message's packs moved up), and ending the run lost the local change it was sending.
- **A failed sticker-pack fetch keeps the stored items** (`ManagedSynchronizeInstalledStickerPacksOperations.swift`):
  `fetchStickerPack` answers nil items when `messages.getStickerSet` fails (logged), and both its callers (a locally
  added pack, the packs whose hash changed) leave that pack's items as stored (M6's O-5: it answered an empty list, which
  was written over a locally added pack's items). A pack whose info the sync then replaces with the server's hash keeps
  its old items until the server's hash changes again.
- **The loops retry a transient error and drop their entry only on a definite answer** (M6's O-6: any error but a flood
  wait or a 5xx, which MTProto retries itself, dropped the entry). Each request of a loop goes through
  `requestRetryingTransientErrors` (`ReadStateRequestRetry.swift`, logged under the loop's tag): a transient error is
  asked again in place with the account's backoff (200 ms per failure, at most 5 s), a definite answer
  (`historyFillRequestErrorIsDefinite`) is logged with its reason and reaches the loop's own error handling, which drops
  the entry as before. Chats and messages: consume contents, "mark all read" of mentions, reactions and poll votes, the
  pending consume and reaction-read actions (`ManagedConsumePersonalMessagesActions.swift`; their tag-summary
  validations are not changed), cloud deletions, clears and leaves (with the delete-channel fallback to leaving on a
  definite answer, and the spam reports), drafts, grouped peers (archive) and viewed stories. The pending actions still
  mark the message consumed locally when the request is definitely refused. The old path's grouped-peers loop sends its
  batches one at a time in log order (the owner's "Fix old path", M6b): a batch starts only when no earlier one is
  running, with every entry queued meanwhile, oldest first, so two moves of one chat reach the server in the order made
  (two batches running at once could land out of order: an archive answered but not yet removed when the app was killed
  was sent again after a newer unarchive, old truth seed 2); the core path's outbox machine already sends so.
  Pins and folders: the pinned chats' `messages.getPinnedDialogs` ends on a definite answer
  (`requestRetryingTransientErrorsEndingOnDefiniteAnswer`; `retryRequestIfNotFrozen` asked every definite answer but
  FROZEN_METHOD_INVALID again for ever) and its `reorderPinnedDialogs` retries; the folders' sync retries
  `getDialogFilters` (an error ended the sync and dropped the entry), each `updateDialogFilter` (the sync's calls only:
  `_internal_requestUpdateChatListFilter(retryingTransientErrors:)`, an interactive edit fails as before), the reorder
  and the tags toggle.
  Stickers and GIFs: the installed packs' (stickers, masks, emoji) `getAllStickers` / `getMaskStickers` /
  `getEmojiStickers` end on a definite answer (they were `retryRequestIfNotFrozen`), and `getStickerSet` (a definite
  answer keeps the stored items, above), `installStickerSet`, `uninstallStickerSet`, `toggleStickerSets` and
  `reorderStickerSets` retry; so do featured packs seen (`readFeaturedStickers`), saved stickers (`faveSticker`; a file
  reference error is still revalidated), saved GIFs (`saveGif`) and recent stickers (`saveRecentSticker`,
  `clearRecentStickers`). Their `.sync` pulls (`managedSavedStickers`, `managedRecentGifs`, `managedRecentStickers`,
  shared with other callers) keep `retryRequestIfNotFrozen`.
  The pull loops and the app log: peer stories (`_internal_pollPeerStories(retryingTransientErrors:)`, from the loop
  only; other polls are sent once, as before), localization (`langpack.getDifference`: a definite answer ends the
  operation; any error went to `.reset`, a full download and a new poll), emoji keywords (`getEmojiKeywords`,
  `getEmojiKeywordsDifference`: a definite answer, a bad language code, ends the operation; `retryRequest` asked it again
  for ever) and the app log (`sendAppLogEvents`: a definite answer drops the batch, as any error did; the batch's
  deadline still applies).
- **A server's pinned list never overwrites a queued local pinned change** (M6b task 8, owner: "Keep local, re-base").
  The writers that replace a folder's local pinned chats with the server's (the account reset, `ResetState`; a
  chat-list first page, `writeFetchedChatListPage`; a pinned-order push with the same chats, the replay's `.reorder`)
  go through `setServerPinnedItemIds` (`PinnedChatsServerWrite.swift`): with a pinned-chats entry queued for the folder
  they keep the local changes (the entry's three-way merge, `mergedPinnedItemIds`, made at once: the local list less the
  chats the server removed since the entry's base, then the server's chats not removed locally) and move the entry's base
  (`previousItemIds`) to the server's list they read; with none they write the server's list as before. Before, they
  wrote the server's list over the local one and left the old base: a queued reorder was lost, and a later local unpin of
  a chat the old base did not hold read as the server's addition and was undone (the outbox truth sessions, core small
  seed 4 of the smoke). Both paths.
  Each of these reads its mark of the pinned lists' server writes when its request goes out
  (`Transaction.pinnedItemsServerWriteMark`; the pushed order, when its batch's state is read), and a pinned sync whose
  `reorderPinnedDialogs` is answered notes its list (`notePinnedItemsServerWrite`, `PinnedItemsServerWrites.swift` in
  Postbox): a write answered after the reader's mark is newer than what it read, so `setServerPinnedItemIds(since:)` takes
  that write's list as the server's (the truth server's old seed 239; owner, 2026-11-05: "Epoch guard, both
  (Recommended)", both paths: a reset read the server's list before the app's reorder landed and wrote it after, its
  entry gone, over the app's pin). In memory, per process, as `ChatListFolderChanges`: a read in flight does not survive
  a relaunch, and one sent after a relaunch is newer than every write answered before it.
  The account reset reads the root list's pinned chats before it excludes every chat and passes them as `local:` (M7b;
  owner, 2026-11-03: "Fix on both paths (Recommended)"): the exclusion empties the stored list, so a queued pin of a chat
  the server's dialogs no longer list (every message deleted elsewhere) was merged away, the entry re-based and the pin
  never sent (core flip seed 118); the merged list now includes such a chat again, pinned. A chat the archive's first
  page holds (the root page names the archive, `dialogFolder`, and `fetchChatList` fetches its page) is left out of that
  local list: a queued pin of a chat archived elsewhere is dropped, the later archive wins (core flip seed 178; owner:
  "Reset sees the archive (Recommended)"). The reset re-includes the chats it lists with no pinning index when its
  answers carry the pinned chats, and the server's list (or the merge, with a change queued) sets the pins, always
  written: the stale pre-reset index kept a pin another device had dropped while its push was lost, which
  `setPinnedItemIds` could not take off once the chat list's entries were removed (core flip seed 108; owner: "Fix on
  both paths (Recommended)"). Both paths (`PinnedChatsRebaseTests`).
- **A chat-list page keeps the folder of a chat whose folder move is queued, or changed since the page was requested**
  (P4, owner: "Keep local folder"; seed 165, owner: "Skip folders changed since request"). `writeFetchedChatListPage`
  (both paths' page) writes no folder for a chat while a grouped-peers (archive) entry of it is queued (the page may
  predate the move's reaching the server), nor for a chat whose folder changed after the page's request went out, by a
  local move (`_internal_updatePeerGroupIdInteractively`) or by the server's folder update (the replay's
  `UpdatePeerChatInclusion` with `changedGroup`). Postbox keeps the changes in memory (`ChatListFolderChanges`,
  `Transaction.noteChatListFolderChange`, `chatListFolderChangeMark`, `chatListFolderChanged(_:since:)`); the old path's
  `fetchChatListHole` and the core's page send read the mark before the request, and the page carries it to its write.
  In memory is enough: a page in flight does not survive a relaunch. Its messages are stored as for any chat. Before, an
  archive page requested before a local unarchive reached the server, and written after the move was answered (its
  entry removed) and the server's folder update applied, put the chat back in the archive (truth old small 165;
  `ArchivePageKeepsLocalFolderTests`, Postbox's `ChatListFolderChangesTests`). Both paths.

- **An older server draft never overwrites a newer local one** (M6b task 8, owner: "Newer wins"). The replay applies an
  incoming `updateDraftMessage` (`applyUpdateChatInputState`, the operation carrying the draft's server date, of
  `draftMessage` or of a dated `draftMessageEmpty`) only when its date is at or after the local draft's timestamp, as
  `_internal_applyFetchedChatInputStates` guards a fetched one; an older one is skipped, logged, and the local draft goes
  on syncing. A draft without a date, or over no local draft, is applied as before. Before, any incoming draft was
  applied: another device's older draft, delivered after the user's newer unsynced one, replaced it and the drafts loop
  then sent the older one (the outbox truth sessions, old small seed 8). Both paths.
- **A local clear keeps its time** (the truth server's drafts, finding C'; owner, 2026-11-05: "Timestamp clears
  (Recommended)", both paths). A cleared draft stores no input state, so the guard above had nothing to compare and an
  older server draft carried after the clear undid it (and the drafts loop then sent it back). The stored chat state keeps
  `clearedAt` while it has no draft (`InternalChatInterfaceState`, an optional key: earlier states read without it, earlier
  builds ignore it): the app's clear (`setOpaqueChatInterfaceState`) by the device's clock, a server clear by its date;
  both guards compare with `localDraftTimestamp`, the draft's time or the clear's.
- **The drafts' sync never sends a draft older than the stored one** (the truth server's drafts, core 114 and old 188,
  traced at old 107 under load; a recommended fix taken under the owner's standing instruction of 2026-11-05, both
  paths). `synchronizeChatInputState` reads the draft once, then sends it after its delay and on every retry; a newer
  draft made elsewhere, stored meanwhile, was put back on the server by the older one. Each attempt now sends only while
  the stored draft is still the one read; otherwise it ends as done (a newer local draft queued its own sync, a newer
  server draft is the server's already).
- **A dialog's draft is applied wherever a dialog is written** (finding A; owner, 2026-11-05: "Apply it (Recommended)",
  both paths). Only the account reset and the chat-list page applied one (`_internal_applyFetchedChatInputStates`); a
  `messages.getPeerDialogs` dialog's draft was dropped. Now the channel reset (`applyPeerDialogsContent`, the core path's
  reset commits too) and the missing chat infos (`resolveMissingPeerChatInfos`) add it as an `UpdateChatInputState`
  replayed behind the date guard; both read-state validations and the monoforum threads' dialogs
  (`storeFetchedForumThreads`, `resolveForumThreads`, a page's `FetchedChatList.threadInputStates`) apply it with the
  page's guard (`_internal_applyFetchedDialogDraft`: non-empty, strictly newer than the local draft or clear).

- **A channel reset stores no message deleted while it was in flight** (M6b gate triage P1, owner: "Fix all three").
  `applyPeerDialogs` (the old path's `resetChannels` and the core path's reset commit) passes its top messages through
  the record of recent deletions and the recent edits since its request went out (`fetchedMessagesWithoutRecentDeletions`,
  `fetchedMessagesWithRecentEdits`, in a Postbox transaction before the state is built), as the account reset does.
  Before, a reset stored its top messages unfiltered: a post the app deleted came back, and the deletion's answer then
  moved the channel's pts over it (truth small 141; `DeletedMessageReturnTests`). Both paths.

- **A local clear records the whole cleared range as recently deleted** (P2, owner: "Fix all three").
  `_internal_clearHistoryInteractively` of a whole cloud chat records 1...its top (Postbox's `clearHistoryToTop`, as
  `removeMessagesInRange` records a range), not only the messages it removed. Before, a fill in flight
  brought older messages never stored here and wrote them under the cleared top (truth small 181). Both paths.

- **No fetch stores a message whose deletion is queued** (P3, owner: "Fills skip queued deletes").
  `fetchedMessagesWithoutRecentDeletions`, which every history fill, the account and channel resets, the chat-list
  fill, the validation, the topic list and the calendar apply, also skips the ids of a queued cloud deletion
  (`CloudChatRemoveMessages`: a removal's ids, a whole-chat clear's ids up to its top). The record of recent deletions is
  per process: after a relaunch a deletion not yet on the server is only in its entry. A definite refusal drops the
  entry, and a later fetch stores the message (truth large 30). Both paths.

Pinned: `OutboxFixesTests`, `PinnedChatsRebaseTests`, `DraftNewerWinsTests`.

## Invariants

Each: the rule; why; where enforced; what pins it.

1. **Only the head runs; only `startFirstOperation()` starts it** (`startHead()`). Completions pop the head as their
   own; two running operations would pop each other's. Pinned: `testStartHeadStartsTheHeadOnce`.
2. **The operation queue is touched only on the manager queue.** It is an unlocked value type, and placement must happen
   in the block that pops. Enforced: debug `assert(queue.isCurrent())` in the accessor, `addOperation`,
   `addPollCompletion`.
3. **Pop first, then check.** A completion acts only on its own entry (kind; id for `custom`, `dispatchEvents`), so a
   mismatch starts nothing. Enforced: `pop<Kind>`. Pinned: `testCompletionPopsTheHeadThenChecksIt`.
4. **No real dispatch where SwiftSignalKit runs inline.** A slice or reset follow-up queued by a real dispatch lets
   queued groups run against the intermediate pts: a hole, a gap wait, an extra getDifference. Enforced: `Queue.async`
   and `deliverOn` semantics, `addOperation` a direct call, the spec's Constraints. Pinned:
   `testSliceContinuationRunsBeforeGroupsPushedMidPoll`, `testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`.
5. **The poll result hops inside `next` (app) or the last inner signal (extension), never via a trailing
   `deliverOn(queue)`.** An inline completion can overtake a value dispatched from another thread; the lost value left
   the app's poll at the head forever or stopped the extension paging early (Q13). Pinned:
   `testDifferenceAnsweredBeforeThePollContinuesIsDelivered` (app), `DeliverOnOrderingCharacterizationTests` (the
   operator shape; the extension's own path has no pin).
6. **`isUpdating` goes false only in `finishPollCycle`, with no reset context pending.** Task start, contact sync and
   the "Updating" state follow it. Enforced: one `currentIsUpdatingValue = false` (by convention). Pinned:
   `isUpdating.values` in `DifferenceCharacterizationTests`, `PushCharacterizationTests`, `EventDeliveryOrderTests`.
7. **Every `DifferenceOutcome` is decided in one exhaustive switch.** An arm that neither ends nor continues wedges the
   queue or leaves `isUpdating` true (Q1, Q2). Enforced: no `default` in `handleResult`. Pinned: a
   `DifferenceCharacterizationTests` case for every outcome except `.replayRejected`, which no harness test reaches.
8. **A committed replay's events are queued whatever follows.** pts has moved past them (Q4); `replace` keeps queued
   `dispatchEvents`. Enforced: `runProcessBatch` and the restart arm insert before replacing. Pinned:
   `testResetInBatchCommitsAndDeliversEvents`.
9. **The coordinator drops its context before `cycleEnded`; the queue starts after an asynchronous replay.** The second
   `finishPollCycle` would hand a live context the events again, and an idle queue would not run them (Q12). Pinned:
   `testTheCycleEndsAfterTheContextIsDropped`, `testAContextWithoutResetsEndsTheCycleWhenTheChainEnds`,
   `testChannelTooLongInDifferenceResetsChannelAfterTheDifference`.
10. **`replace`'s `nextId` must not touch the operation queue.** It runs while the caller holds the queue's value
    through the computed accessor, so a nested access is lost. Enforced: `replaceOperations` passes only `getNextId()`.
    Pinned: nothing directly; `testReplaceQueuesABarrierOnlyWithSomethingToCarry` pins only when `nextId` is called.
11. **A differenceTooLong reset keeps its poll at the head until done; the follow-up goes in at `.first`.** No batch
    runs against the pre-reset state and the follow-up precedes groups pushed meanwhile. Pinned:
    `testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`.
12. **Never give up on a transient error; back off where a loop is the risk.** A stopped sync leaves the account
    silently stale (owner rule). Only definite answers end a retried request: AUTH_KEY_DUPLICATED on getDifference
    (a session reset that poll covered queued nothing since launch sync time Part 2, so the chain ends there with no
    further poll: the key is dead; before, the reset's own poll asked once more),
    CHANNEL_PRIVATE and CHANNEL_INVALID on channel polls, a fill's definite
    answer (a `TL_` text or CHANNEL_PRIVATE under any code, any other 4xx but a flood wait), after which the fill closes
    nothing and is started again. A history fill's confirmation and the reset's `getDialogs` retry a definite answer
    too, by the owner's decision (Open issues). Every resolve stage asks again after a transient failure until the
    server answers, a definite answer ending it, logged (`requestRetryingTransientErrorsEndingOnDefiniteAnswer`): the
    chat-info stage (`resolveMissingPeerChatInfos`; truth seed 63, M7a round 5: a chat below the account reset's page
    that got a message stayed unlisted for good when that one request failed), and since M7b's Part 0 (the owner, A1:
    both paths) the reply targets and referenced messages (`resolveAssociatedMessages`, D1;
    `withResolvedAssociatedMessages`, D2, also inside a history fill's follow-up, D8), the custom emoji files
    (`resolveUnknownEmojiFiles`, D3) and the stories (`_internal_getStoriesById`'s resolve variant, D4; `ResolveStageRetryTests`, both targets); before, each
    dropped its error and the reference was never asked again. The thread-info stage keeps its background retry
    (`pendingForumThreadInfos`) and now also asks for a forum first seen in the batch (its peer read from the batch,
    D5; a pending thread whose peer is not stored yet is kept and asked again after the backoff). `resetChannels` (C6)
    is not retried. The
    read-state requests retry a transient error and end on a definite answer (`readStateRequestRetryingTransientErrors`,
    "Read state"), and so do the operation-log loops (`requestRetryingTransientErrors`, "Operation logs"; the pinned
    chats' getPinnedDialogs now ends on any definite answer, FROZEN_METHOD_INVALID among them). A live location's
    refetch (`_internal_refreshLiveLocationMessages`, invariant 14) retries a transient error with the read-state
    backoff (`requestRetryingTransientErrorsEndingOnDefiniteAnswer`) for as long as a chat's banner or map shows the
    live location (the owner, 2026-11-24: retry while the banner or the map is visible); a definite answer writes
    nothing and ends it, and the message is asked again on the chat view's next emission at least 5 minutes later. Once
    no banner or map shows it, the refetch is cancelled, and the next one to show it asks at once
    (`LiveLocationRevalidations`). Enforced:
    `retryingDifferenceRequest`,
    `consecutiveResetDelay`, `staleRestartDelay`, the confirmation and fill retries. Pinned:
    `testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`,
    `testResetThatStaysSlowerThanTheRecordBacksOffBeforeEachRestart`, `HistoryFillRequestErrorTests`,
    `testAFailingRefetchIsAskedAgainWhileAChatShowsIt`, `testAFailingRefetchStopsOnceNoChatShowsIt`.
13. **The notification extension never resets the account, never queues an operation, never touches `isUpdating`**
    (the share extension's standalone manager never gets `reset()`, so it queues nothing either). It shares the
    database on a short budget; its old `preconditionFailure()` crashed every non-channel push (Q3). Enforced:
    `.tooLong` writes nothing; `grep -rn '_internal_resetAccountState(' Sources | grep -v '///'`. Pinned:
    `testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp`, `NotificationExtensionPollOutcomeTests`.
14. **The history fill (private chats and basic groups) deletes a stored message only after the server answered for
    its id (`messageEmpty`, or left out of the answer: owner, 2026-10-25), and only if it is unchanged; the reset
    deletes, without asking, only the stored messages above a fetched dialog's top message; the chat-list fill
    deletes none, and leaves a private chat's or basic group's stored messages above the top it fetched under a hole,
    for the chat's next history fill to confirm (owner, 2026-10-25); none of them stores a fetched message that
    Postbox's record of recent deletions holds, and each stores, in place of a fetched message, the edit of it that
    Postbox recorded since the fetch's request went out (owner, 2026-10-25).** An error (FLOOD_WAIT included) must not
    look like a deletion; a concurrent write wins; an answer can predate a deletion or an edit that landed while it was
    in flight. A live location's refetch (`_internal_refreshLiveLocationMessages`: another person's live location a
    chat shows, not updated for 5 minutes, so that a stop or a deletion missed in a gap ends it) confirms its stored
    messages as the history fill does, in private chats, basic groups and channels alike (a channel's refreshed posts
    stamped with the answer's pts). The reset
    may delete above the top
    because it moves pts to the reply pts, which precedes its dialogs answer, so whatever is newer than the answer is
    delivered again; the chat-list fill moves no pts, so it may not, and the hole it leaves lets the history fill ask
    instead: after a reset, a chat beyond its first dialogs page is where a message deleted during the gap waits
    (truth server, large-world seeds 698 and 916). Enforced: `confirmStoredMessages` and
    `applyStoredMessageConfirmation` (against the `stableVersion` read with each candidate), reached from
    `fetchMessageHistoryHole`, which reads its candidates with `historyFillReconciliation`;
    `storedCloudMessagesAboveTopMessages`, read by `_internal_resetAccountState` (deleted) and `fetchChatListHole`
    (left under a hole, private chats and basic groups only; a channel's revalidation covers its own);
    `fetchedMessagesWithoutRecentDeletions` (Postbox's `RecentlyDeletedMessages`: 5 minutes, at most 10 000 ids);
    `fetchedMessagesWithRecentEdits` after it at every one of its calls (Postbox's `RecentlyEditedMessages`: the latest
    edit of each message, 5 minutes, at most 1000 messages; recorded by `applyEditMessage` for every edit, whether a
    stored message took it or none was stored, by `applyAddMessages` for a message delivered in order with an edit date
    (a difference folds the edit of a message created in its range into `new_messages`, with no `updateEditMessage`:
    `testAnEditFoldedIntoTheDifferencesNewMessageKeepsTheEdit`, the old path's `testDraftSessionsSmoke` flake), by
    `applyUpdateMessageWidgetData` for a stored widget whose state it
    changed, and by the shared-widget poller (`WidgetPublicDataPolling`) for a stored widget whose state a poll
    changed; beside the edits, the parts an update changed alone (`Transaction.recordMessagePart`), for a message
    stored or not, merged into an answer's copy as the replay merges them, the rest as the answer brought it: a
    reaction update's reactions by `applyUpdateMessageReactions` (`recordRecentReactions`), a poll update's results by
    `applyUpdateMessagePoll` when it names its message (`recordRecentPollResults`), a pin or unpin by
    `applyUpdateMessagesPinned` (`recordRecentPin`, `PinnedMessagesUpdateTests`), an edit superseding the parts
    recorded before it (truth seeds 340 and 849 of 251-1000, `testAFillAnsweredBeforeAReactionOrVoteKeepsThem`), and
    returned only to a fetch whose request went out before it was
    recorded, `since`: the fill's answered attempt, the follow-up's start, the reset's and the chat-list fill's first
    request). Both records are in memory, the process's own, so what the notification extension deleted or edited is in
    neither: a history fill or a revalidation whose answer was on its way while another process committed and the chat's
    feed moved (a channel's pts, the account's for a private chat or basic group) stores nothing and asks again
    (`ForeignFeedMark`, over Postbox's `externalCommitSequence`): on the core path as `raced`, on the old path after
    0.2 s, then 0.2 s more each time, at most 5 s. Before (2026-12-16), a message deleted on the server after its page was
    answered came back when the extension applied the deletion, under a closed hole, and nothing removed it. The other
    writers of fetched messages still rely on the records alone (Open issues).
    Pinned: `AnotherProcessDeletionTests`, `testResetDeletesAStoredMessageAboveTheTopWithoutAsking`,
    `testResetDeletesAMessageNewerThanTheAnswerAndTheFollowUpDifferenceBringsItBack`,
    `testChatListFillLeavesStoredMessagesAboveTheTopAlone`,
    `testChatListFillLeavesMessagesAboveATopUnderAHoleTheNextHistoryFillConfirms`,
    `testFillDeletesWhatTheServerNoLongerHasAndRefreshesWhatItStillHas`,
    `testCandidateWrittenDuringTheConfirmationIsLeftAloneUnderAHole`, `HistoryFillRecentDeletionTests`,
    `ChatListRecentDeletionTests`, `RecentEditTests`, `WidgetDataUpdateTests`,
    `testAFillInFlightDoesNotOverwriteAPolledState`, Postbox's `RecentlyEditedMessagesTests`,
    `LiveLocationRevalidationTests`.
15. **Each reset attempt that gets a chat list writes its state in one transaction after every answer; pts moves in it;
    qts, date, seq are kept.** A `dialogsNotModified` answer writes nothing (pts stays, so the next getDifference meets
    differenceTooLong again); answers too old to store (`FetchedAnswerAge`) write nothing, and the reset starts again. A
    process killed midway redoes the reset; the kept qts lets the follow-up fetch secret messages (G10). Pinned:
    `testResetWhoseAnswersOutlivedTheRecordFetchesTheChatListAgain`,
    `testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`.
16. **A replay is one synchronous call inside the caller's transaction.** Postbox disposes a transaction when its
    closure returns and asserts on later use, and only writes made inside commit with the pts they advance; the two
    closures that outlive it capture copies, never the context. Pinned: none dedicated.
17. **A verified replay writes nothing unless the final state holds every snapshot peer (each `initialState.peerIds` in
    its `peers`, stored or carried by the batch) and every state it moves is still at its snapshot value** (the account
    state if the log has an `.UpdateState`, each channel it moves with `.UpdateChannelState`). A stale final state would
    move pts back or skip updates; this decides races between polls of one channel. The asynchronous reset is the one
    unverified replay (C1). A refused replay of a pushed batch or of the app's getDifference is followed by a
    getDifference; a refused replay of a view poll, of the extension's channel poll or of the extension's getDifference
    is followed by nothing (the view poll's next cycle polls again). An update that no getDifference returns must
    name only the peers its replay cannot do without: an ephemeral message (no pts) requires only its chat, since its
    sender often comes in an `updateShort` without users, and a refused replay would lose it for good. Pinned:
    `ReplayRejectionTests`, `testAVerifiedReplayOfAStaleStateIsRefusedAndTheChannelResetPolicyReplaysIt`,
    `EphemeralUnknownSenderTests`.
18. **State writes follow every content operation** (`applyStateAdvance` after `applyContentOperations`, last value per
    kind and channel); `finalize()`'s writes come after both. Content operations read stored state that must not have
    moved yet. Pinned: `testStateOperationsNeitherEndABatchNorReachTheContent`,
    `testTheLastValueOfEachStateOperationWins`.
19. **Every `AccountStateMutationOperation` case is placed in three switches without `default`**
    (`AccountMutableState.addOperation`, `batchContentAndDeferStateOperations`, `applyContentOperations`), so a new
    operation cannot compile until its index update, batching and replay are decided. Pinned: the compiler.
20. **No overlapping access to `ReplayContext` members.** A class member overlap traps at run time, only on the path
    that reaches it; the `inout` uses (`recordPeerActivityTimestamp(... into:)`, `recordUpdatedWebpage(... into:)`) and
    the re-entrant `applyDeleteMessages` callback do not overlap. Pinned: nothing measures it.
21. **No `[weak]`/`[unowned]` capture list in `Sources/State/Sync/`** (the grep `'\[weak\|\[unowned'` there is empty):
    Swift 6.4 miscompiles one such shape (CLAUDE.md). Pinned: the grep.
22. **A notification fires only for a message not stored before the replay**, or a replayed message notifies twice.
    Enforced: `filterStoredMessageIds` in the prepass. Pinned:
    `testPrepareListsOnlyIncomingTopMessagesThatAreNotStored`.
23. **`AccountFinalStateEvents` keeps 36 fields, each set by `init()`, `init(state:)`, `union(with:)` and the test
    helper; events union in replay order.** A defaulted field compiles and is dropped at every merge; reversed order
    delivers stale state. Pinned: `testStoredFieldCountMatchesEveryInitAndUnion`, `testUnionMergesEachFieldByItsPolicy`.
24. **`followUp` precedence: discard, poll, gap wait, apply.** A discarded batch is never replayed; a forced poll
    supersedes a gap wait. Pinned: `testFollowUpForEveryFlagCombination`.
25. **Poll requests insert with `updateValue(_:forKey:)` behind an absent-key check; `polls` is private.** On an
    Optional-valued dictionary `polls[id] = nil` removes the key, which made seven sites no-ops (G1). Pinned:
    `testAPollRequestWithoutAHintIsARequest`, `testTheFirstPollRequestKeepsItsHint`, `ChannelPollSiteTests`.
26. **`applyChannelTooLong` decides by the channel pts of `UpdateInterpreter.state`, the batch's starting snapshot's.**
    Earlier updates may have advanced `updatedState` without filling the gap. Pinned: not separately.
27. **Keep the containers whose iteration order decides an order:** channel recovery's (`polls` a dictionary;
    `gaps`, `channelIds`, `channelsToPollExplicitely` sets; `pollChannelSignals` merged in index order), which set the
    branch merge order; interpretation's `updatesByChannel` (`sortedUpdates`), which sets the order in which channels'
    updates are interpreted; the replay's `StateAdvance` (`channelStates`, `invalidatedChannelPts`,
    `channelSynchronizedUntilMessageIds`), which sets the order of the channel-state writes. Swift's dictionary and set
    order is per process, so the rule keeps how each order is produced. Enforced: the spec's Constraints, which name
    channel recovery's; the other two only by this rule. Pinned: none can be.
28. **A history fill never creates a `ChannelState`;** it only raises an existing `synchronizedUntilMessageId`. pts is
    the poll's to set; the raise keeps the next previous-state hole off what the fill closed. Pinned: none found.
29. **At most one full hole per unpolled period for a channel outside the chat list** (`addedHoleWhileStale`). A chat
    re-subscribes its view after every fill, and a hole each time wiped what the fill stored. Pinned: none found.
30. **A channel the account is not a member of keeps no read state** (`NonMemberChannelReadState.swift`, from master's
    `ed476ab8b5`): the server keeps none, so the client neither stores nor sends one; a monoforum keeps its own.
    Enforced: `applyContentOperations` skips `.ReadInbox`, `.ResetReadState`, `.ResetIncomingReadState` and a
    main-chat `.UpdatePeerChatUnreadMark` for one (`readStateOperationTargetsNonMember`, judged by the peer stored when
    the operation comes up, so a join merged earlier in the same replay counts); the prepass's read maxima leave the
    same operations out (`cloudReadInboxMarks`, judged by the batch's final peers); `synchronizePeerReadState`
    confirms a queued operation for one without sending it; `updatePeersCustom` queues a read-state validation when
    a stored channel becomes a member (`channelJoinNeedsServerReadState`). Pinned: `NonMemberChannelReadStateTests`
    (the helpers), `NonMemberChannelReplayTests` (the replay's skip, judged when each operation comes up).
31. **No hidden gap** (owner, 2026-11-15: a message missing while its neighbours were shown "should never happen";
    `docs/superpowers/specs/2026-11-15-chat-history-no-hidden-gap-design.md`). In every space of a chat (its main
    history, each tag's space, each thread's), outside the space's holes, no server message is missing below the newest
    stored one, and no open view shows a message on both sides of a missing one. A message lies in its chat's main
    history, its tags' spaces and its thread's; a rule about a range of a chat holes that range in every space it
    concerns. Postbox holds R1–R3 and R6 for every writer; TelegramCore names the in-order ones and moves the anchors.
    (R0–R6 are the design's rules; the open issues' R ids are another list.)
    - **R0, an anchor per chat.** Postbox keeps one per chat and message namespace (`MessageHistoryAnchorTable`, the
      chats `SeedConfiguration.messageHistoryAnchoredNamespaces` names): the newest id below which nothing is missing
      in any space. TelegramCore reads and writes it only through `HistoryAnchors.swift`; a channel's is mirrored into
      `ChannelState.synchronizedUntilMessageId` (older builds read it), a private chat's or basic group's is the newest
      message the account's in-order delivery stored there, or what the account reset set, and Postbox raises any
      anchor over closed holes up to the newest stored message (`raiseMessageHistoryAnchor`, as after a fill to the
      top). A database from before anchors takes them from the state or the newest stored message at the first read
      (`initialMessageHistoryAnchor`; repairs are forward only); a channel without one in its state takes its newest
      stored post when no hole lies at or above it, none otherwise (a channel
      opened from News keeps its posts in the whole-history hole). A channel's is read as the higher of Postbox's and the
      mirror (`storedMessageHistoryAnchor`, the seed's `storedMessageHistoryAnchor`): this build keeps the mirror at or
      below Postbox's, writing it first when it sets one (`setHistoryAnchor`), so a higher mirror is an older build's
      after a downgrade and an upgrade again, which moved it over a too-long answer's hole.
    - **R1, the anchor means what it says**: every server message of a space at or below it is stored or under one of
      the space's holes. It moves only on in-order delivery (R3), a too-long answer (its hole starts just above the
      anchor, at 1 without one, never above the newest stored message: `ReplayPrepass.prepare`), a fill that reaches the
      top (raise only, to the newest message it stored, not its answer's newest: one deleted since stores nothing, and
      the anchor above it would leave a message that neither it nor a fill closing meanwhile stored under no hole,
      `testAFillsRaiseOverItsDeletedPageLeavesNoIdBelowTheAnchorUnheld`; and every main hole it passes goes into every
      space first, each thread's above its fill mark: the fill proves the main history only, and a thread or a tag
      filled to its top earlier would hold a message made unseen since under none of its holes below the anchor,
      `raiseHistoryAnchorOverMainHoles`, `testAFillToTheTopLeavesNoCommentOfAThreadBelowTheAnchorUnheld`,
      `testAFillToTheTopLeavesNoPhotoBelowTheAnchorUnheld`; Postbox also raises it to just below the lowest hole above
      it), a dialog
      that gives a chat its first anchor (the dialog's top, with `[1, top − 1]` holed in every space, with nothing
      stored there too, since a history a fill closed earlier says nothing of a message the difference still owes
      below the top, `testAPagesFirstAnchorHolesEverySpaceBelowTheTopWithNothingStored`:
      `setHistoryAnchorFromDialogTop`, `setFirstHistoryAnchorsFromDialogTops`, from `fetchChatListHole`,
      the pinned-chats sync and the chat filters' peers; a private chat or basic group that keeps stored messages
      above its top takes none, since in-order delivery over it would clear the hole they wait under for their next
      fill: an account reset's chat beyond the first page keeps there the ones the server deleted during the gap,
      `testMessagesDeletedDuringAResetStayUnderAHoleAfterAPagesFirstAnchorAndAnInOrderMessage`; a channel without a
      state keeps an anchor above the top, which a fill to the top raised meanwhile, since in-order delivery from the
      state the same write gives it would clear the account reset's hole over the posts above the top, which the server
      may have deleted (phase C2's H3, 2026-12-02, `testAStatelessChannelsDialogTopKeepsTheHoleOverWhatItStoresAbove`;
      one at or below the top is raised to it over `(anchor, top − 1]` holed in every space, from 1 without one, as a
      pts jump does: what the anchor proved is stored or holed already, owner 2026-12-13,
      `testAStatelessChannelsDialogTopRaisesALowerAnchorOverItsHole`; `setNewChannelStateFromDialogTop` reads the anchor
      before it writes the state, whose mirror Postbox reads the anchor through and raises: read after it, it was the top
      raised over the posts stored above it and nothing below the top was holed, test 6's seed 200,
      `testAStatelessChannelsDialogTopReadsTheAnchorBeforeTheStatesMirror`), a pts jump (R4) and
      the interactive clear (raised to the cleared top: Postbox's `clearHistoryToTop`, under the `deleteHistory` law;
      every other clear claims nothing, it holes what it deletes). Postbox raises it before every store too, so a
      message that took its id in place (the account's own send, `updateMessage`, which moves none; the send sites then
      call `storeSentMessageInPlace`, which raises it at once) is not holed below the next store above it. A chat
      without one pays one fill of its whole history: a view opened on it shows no cached message until its first page
      comes back. A channel thread's fill mark is R1 for that thread alone: the newest id a fill of the
      thread's own space saw with nothing unproven below its page (`raiseHistoryThreadFillMark`, guarded in Postbox's
      `raiseMessageHistoryThreadFillMark`), above which every hole into every space starts in that thread
      (`addHoleInEverySpace`), so a stateless discussion group's first too-long answer does not make an open comments
      view fetch its thread again (review 2's R-I2, `testATooLongAnswerAfterTheOpenersFillAsksTheThreadNothingAgain`).
    - **R2, every store other than in-order delivery holes below itself**: a message above the anchor is stored with
      `[anchor + 1, id − 1]` holed in every space it lies in (`AddMessagesLocation`; Postbox's
      `storeKeepingHistoryAnchor`), so a writer added later is safe without knowing the rule. A history fill
      (`.Fill(space, threadId:, range:)`, `historyFillStore`) is exempt in its own space only where it closes and below
      that space's floor (the highest of the anchor, the space's newest message stored before the page and, for a
      thread, its fill mark): between the floor and its page it holes its own space too (`holeFillSpaceBelowPage`), so a
      comment link's page above a thread closed to its top earlier leaves the comments made unseen since under a hole
      (`testACommentLinksPageAboveUnseenCommentsHolesThemInTheThread`), and a main page not over a hole never lets the
      derived anchor rise over what it says nothing of (`testAFillNotOverAHoleHolesItsOwnSpaceBelowItsPage`), even a
      page below the range it closes (a confirming chat's plan cut just above a candidate: it holes up to just below the
      page, over a message the account's difference still owes,
      `testAFillWhosePageLiesBelowItsRangeHolesItsOwnSpaceBelowThePage`); a fill over its hole adds nothing. A main fill holes the other spaces below its range, a thread's, tag's or pinned list's
      fill holes the main history and the message's other spaces below each message. A comment thread fetched by its
      post closes no hole and stores `.Random`. A fill whose space proves a newer id since it went out (its newest
      stored message by id, which imported history's old dates set apart from the space's newest by date: Postbox's
      `getMessageHistorySpaceNewestId`; or the chat's anchor or, in a thread's own space, the thread's fill mark when higher: raises that
      outlive their pages; `historyFillSpaceProvenTop`, read before the request as `newestAtSend` and again at the
      commit) keeps, of its closed range, what lay under a hole of the space between its answer's newest message and
      that newer id (`historyFillHolesKeptBelowNewerStore`; the close skips it): its answer says nothing of what came
      after its request, and an id there under no hole is stored already, so it re-holes nothing delivered in order
      meanwhile. Two fills of one chat's top in flight on the old path (the preloader's and the view's) are the case:
      the later one's page, or its raise of the anchor to the top with its page deleted since, stands above ids the
      earlier one never saw (`testAFillAnsweredBeforeAnotherFillsPageKeepsTheHoleBelowIt`,
      `testAFillAnsweredBeforeAnotherFillsRaiseKeepsTheHoleBelowTheAnchor`), and two fills of one comment thread (the
      old path's opener and the thread view's hole tracker), the later one raising the thread's fill mark over a comment
      it left under the thread's hole (`testAThreadsFillMarkOverADeletedPageLeavesNoCommentUnheld`). An empty answer
      counts as one whose newest message lies just below its closed range. A newer id proven before the fill went out
      keeps nothing: the answer saw every id below it, so a fill below it answered empty closes
      (`testAFillBelowAMessageStoredBeforeItWentOutClosesItsRange`).
    - **R3, in-order delivery clears only what it proves** (`.InOrder`: a channel's pushes in order and its difference,
      `UpdateInterpreter+Channels.swift`, `ChannelPolling.swift`; the account's for private chats and basic groups,
      `accountInOrderLocation`): it clears every hole from the anchor to its highest id, in the main history and in the
      threads it delivers to, and moves the anchor there; above that, holes go only where nothing is stored above. Onto
      no anchor it proves nothing below its lowest id, which is holed in every space, and clears no hole inside the
      batch (one message at a time would). A dialog's top (`.UpperHistoryBlock`) clears holes only above the batch's
      highest id, and only when nothing of the chat is stored above it. Both clear above only for a batch above the
      anchor: one at or below it (an owed message a fill to the top passed, the page above it deleted since) proves
      nothing of what lies above it, so the next owed message and a message stored just above the anchor under a hole
      keep their holes, and the batch's own messages wait under theirs for a fill (Postbox's
      `testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverTheNextOwedId`,
      `testInOrderDeliveryBelowTheAnchorKeepsTheHoleOverAStoredMessageAboveIt`,
      `testADialogsTopBelowTheAnchorKeepsTheHoleOverTheNextOwedId`; at the anchor itself
      `testADialogsTopAtTheAnchorClearsNoHoleAboveIt`, `testInOrderDeliveryAtTheAnchorClearsNoHoleAboveIt`). The
      account reset clears from a top up itself once nothing is stored above it (`clearHolesAboveStoredTops`): where it
      deleted a ghost tail above the top, and for every listed channel whose stored pts is at or below its answer's,
      since it keeps a channel's anchor and a quiet channel's top, at the anchor, would stay under the reset's hole
      (`testAnAccountResetLeavesAQuietChannelsTopOutOfItsHole`). An anchor above that top comes down to it with the
      clear: what lies between them may be owed, and a store at or below the anchor holes nothing below itself
      (`testAnAccountResetAtTheAnswerLeavesNoOwedPostBelowAnAnchorAboveItsTopUnheld`). A channel, and a chat another
      writer moved past the reset's answer, keeps what is stored above its top, under the reset's hole and not cleared
      above (`testAResetKeepsAChannelsPostAboveItsTopUnderItsHole`; "`differenceTooLong` and the account reset", its
      ghost tail; the model's `channelReset`), a private chat or basic group anchored at its newest stored message
      (`testAnAccountResetKeepsAMessageAboveItsTopUnderAHoleBelowLaterInOrderDelivery`; the model's `resetPast`), also
      when its dialog lists no top (`testAnAccountResetAnchorsAChatWithoutATopThatKeepsMessages`; `resetPastNoTop`), and
      with the account past the reset's pts every listed one, its top under the reset's hole for its next fill to
      confirm (`testAnAccountResetPastTheAnswerLeavesAChatsTopForItsNextFillToConfirm`) and its anchor never below that
      top (`testAnAccountResetPastTheAnswerAnchorsNoLowerThanATopDeletedInFlight`).
    - **R4, a pts jump is a reset**: a page or reset that moves an existing channel's pts forward without the channel's
      difference (the old path's chat-list page, `_internal_resetAccountState`) holes every space from the anchor to its
      top and makes the top the anchor (`setHistoryAnchorForPtsJump`); the page never lowers a pts.
    - **R5, owed messages are held**: a push while its chat is behind (a channel's pts gap, the account's for the
      others) waits for the difference on both paths.
    - **R6, an open chat holds a newer message back**: a loaded view clips nothing by a hole added after it was made, and
      neither it nor a view made anew around what the chat showed shows a message beyond a hole from what it showed
      (`HistoryViewHoldBack`; Postbox's guide, "A hole added under a loaded history view"). A comment thread's view
      (`.external(.thread)`: a megagroup's reply thread, a post's comments) does the same with its thread's holes, which
      Postbox applies to it once loaded, and its context makes it anew from the store's thread holes as they change, up
      to the thread's newest comment known (`ReplyThreadHoleTracker`, `PostboxViewKey.messageHistoryThreadHoles`). The
      account's own sent
      message keeps its local id and its place while the chat is behind the send (`sentMessageCloudIdIsInPlace`, in
      `applyUpdateMessage` and the album's apply): it is delivered, so never sent again, and takes its Cloud id at the
      end of a replay or a main history fill once its gap has filled (`applyDeferredCloudIds`,
      `DeferredCloudIdMessageAttribute`, the local tag `.DeferredCloudId`): the chat's state has reached the pts before
      the send's update and no hole lies between the id and the newest message stored below it, the id included, or the
      Cloud id is stored already (the copy merges into it). A newer message stored out of order does not count, since
      R2's hole below it covers the id (`testASentMessageKeepsItsPlaceWhenANewerMessageIsStoredOutOfOrder`). Meanwhile
      a reply to it, its forward and its
      deletion name the Cloud id (`sentMessageReferenceId`, `forwardSourceId`): forwarded, it is the server's message,
      not a new upload; deleted, the Cloud id is deleted here and on the server too, so no answer brings it back.

    Pinned: `MessageHistoryAnchorTests`, `MessageHistoryViewHoldBackTests`, `MessageHistoryViewKeptMessagesTests`,
    `MessageHistoryExternalThreadViewHoldBackTests`, `MessageHistoryThreadHolesViewTests`,
    `MessageHistoryThreadsTableTests` (PostboxTests); `HiddenGapTests` (the incident and each rule; a page of the
    difference and a push of several messages each stored as one batch), `ResetGhostTailTests` (the reset's tops),
    `ReplyThreadHoleTrackerTests` (comment threads), `ChannelTooLongAnchorTests`, `ChannelTooLongOpenChatTests`,
    `ChatListHoleFillTests`, `ResetCharacterizationTests`,
    `ReplayPrepassTests.testPrepareStartsEachPreviousStateHoleAboveTheAnchorOrAtOne`; differential test 5
    (`HistoryIndexDifferentialTests`) runs these rules on Postbox and on the Lean model's history store one operation at
    a time and compares the holes, the anchor and the fill marks after each (`SyncCore/CLAUDE.md`);
    `HistoryAnchorLagTests` (an anchor write takes its derived value at once, Postbox's `setMessageHistoryAnchor`: a
    chat-list page's pts jump below a channel's stored top no longer lets in-order delivery strip a hole; the replay
    raises a channel's synchronized-until anchor after its previous-state holes); the truth server judges G after
    every step (`judgeHiddenGaps`, `TRUTH_HIDDEN_GAP=0` turns it off): every chat's main history, the threads and pinned
    lists the session opened, and what every open view shows (`TruthOpenView`, made anew around what it showed on a
    hole's update; `TruthThreadView`, a megagroup's comment thread over `ReplyThreadHoleTracker`). The Lean model proves
    G on the main history, in every thread and tag space and of every open view (`history_agrees_always`,
    `history_agrees_in_always`, `history_views_always`; `SyncCore/CLAUDE.md`, History), in channels, private chats and
    basic groups: R1–R6 in every space with Postbox's derived anchor, in-order delivery as the host batches it (a page
    of the difference delivers the lowest owed messages as one batch; a push of several messages of one chat is one
    batch too, proved to end where each of them missed and then a page of all of them would: `newMessages_chain`), a
    fill's holes below its page (from the start of the range it closes, or from the page's lowest message when the page
    lies below it) and in its messages' other spaces, the holes a fill keeps below a newer message its chat proved while
    it was in flight, a thread's fill mark, the fill to the top, links, a dialog's top with the first anchor it gives,
    and the account reset's write of a private chat, a basic group and a channel (`channelReset`, each way the reset
    meets one); both liveness theorems hold per viewed space
    (`history_synced_reachable`, `history_revalidated_reachable`). Outside the model: the anchors of
    stores from before this rule (repairs are forward only), the account's own sent message taking its id in place in
    a channel that owes its difference or was never anchored (the model's sends go to a chat it holds complete), a
    retag of a message the store does not hold (a pin of an unheld message writes nothing, so a fill of the pinned list
    sent before the pin may close over it) and a re-store that rewrites a held message's tags in place (`addMessages`
    over a held id; since 2026-12-11 it holes the spaces it joins as a retag does, `retagHeldMessages`, but the model's
    store and server share one map of a message's spaces, so it never draws one), two reads by date over imported history
    (`messageIndicesWithTag(range:)`, a confirming chat's tag fill's candidates, misses an imported message inside its
    range, which then stays stored outside a hole; `MessageHistoryThreadHolesView.newestId` drops a comment view's
    holes above the newest by date), `.threadFromChannel` (its `.Random` store is, to the model, a store out of order), R4's
    pts jump as a move of its own (the model's is the too-long answer's write), a view's clip by a hole it was made with
    (the host shows at most what the model shows, less a lowest segment), a view opened around a message (a link, a
    post: the model's open at the bottom), a private chat's or basic group's fill that does not reconcile (a
    live-location tag's or a custom tag's, spaces the model does not have: the model's chats confirm all their fills or
    none), the
    account reset of a private chat or
    basic group with an anchor that its pages do not list (the model's reset stores every confirming chat's top), a
    forum's topics a channel's account reset holes from 1 (the model's reset holes a thread from above its fill mark:
    the host holds more), a dialog's top the server deleted after the answer was built, its deletion not heard here yet
    (stored as a ghost until its chat's difference, its history validation or, with the account past the reset's pts,
    its next fill removes it; the model's tops are server ids),
    and the old path's fills: the model's commit
    is the core path's machine (one fill per key; a page sent before a gap or a too-long answer writes nothing), while
    the old path's preloader and view fill one key at once and write such a page,
    which I-2, its host tests and the truth server cover.
    Since phase C4a the model's tags are Postbox's thirteen and a forum topic's tag spaces (its media tab, its pinned
    bar) are spaces of the model too, holed in Postbox and seeded lazily (`submodules/Postbox/CLAUDE.md`, "A topic's
    tag spaces"); since C4a.2 so are Saved Messages' custom-tag spaces, and the model has every other write Postbox
    makes to the index: a deletion by ids or by a range, a retag (which holes below the message in each space it
    joins), the account's own sent message taking its Cloud id in place, the interactive clear and the clears that
    claim nothing, and a history's start. Imported history's dates no longer reach a fill's floor or I-2: there every
    space's newest stored id is read by id (two reads by date remain, above). Each claim is a named move whose callers a build check lists (`Sources/State/CLAUDE.md`,
    "The census"). Five rest on server laws the client cannot check, assumed here and asked of the server as P24's
    items 17–21 (`docs/superpowers/specs/2026-11-27-sync-server-api-proposals.md`): a forum topic's history starts at
    its creation message; a chat's at its creation or migration message; a topic is empty but for its creation message
    when `channels.createForumTopic` is answered; once `deleteHistory` with `max_id` is answered, the account's history
    up to it is empty; `updateChannelTooLong`'s `last_message` is the channel's newest message at the update's pts
    (layer 238's carried top, trusted by the owner 2026-12-13). Every rule of Postbox's index is a Lean decision proved to write what the model's store writes
    (`SyncCore/CLAUDE.md`, `Proofs/Index/`: the four stores, the anchor's raise and write, the fill mark, a hole in one
    space and in every space, a range closed, a history's start, a retag, the sent message in place, the clears), but
    two writes Postbox keeps in Swift: an anchor written as none (a reset's) and a whole chat's clear by dates. Postbox
    runs them under `PostboxIndexRules.lean`, the app's default since C4a landed (`provedHistoryIndexDefaultRules`), and
    checks its Swift against them under `.checked`; the server's killswitch and Debug Settings take the Swift rules back
    (`Sources/State/CLAUDE.md`, "The proved history index's switch"), which test 5 keeps equal to the model
    (`TelegramCoreTests` runs the old path on `.lean`, `TelegramCoreTestsSwiftIndex` on `.swift`,
    `TelegramCoreTestsLeanSyncCore` and `TelegramCoreTestsOneMachine` on `.checked`, differential test 5 all three).
    **The Swift rules go one release after the first release with the proved index as the default**, the killswitch not
    needed by then: `.swift` and `.checked` with what only they use (Postbox's Swift bodies of the rules `.lean` decides,
    `ProvedIndexCheck.swift`, `IndexSideBySideTests`, the Swift side of `ProvedIndexRulesTests` and of test 5, and test
    5's alternation), the switch (`ProvedHistoryIndexSwitch.swift`: the killswitch, its latch, the Debug Settings row)
    and `TelegramCoreTestsSwiftIndex`; the two Lean targets then run `.lean`. What the index decides nothing for stays
    Swift: an unanchored chat's stores, an anchor written as none, a whole chat's clear by dates. Since phase C4b.1 two
    composite writes are linked Lean, proved against the model's (`SyncCore/Writes/`, `Proofs/Writes/`): a dialog's top
    with its first anchor (`writeDialogTop` writes `HStore.dialogTopAll`) and a fill's commit with its guard (`writeFill`:
    the guard is `closeOk`/`staleCloseOk` on the world's records; its steps, the close and the fill to the top's raise
    expanded over what the host reads where they apply, write the model's commit up to `HStore.Same`,
    `writeFill_runs_same`). Since phase C4b.2a two more: the account reset's write of one chat (`writeResetChat`, by the
    reset's passes, writes `HStore.resetChat`, `writeResetChat_refines`) and a channel's previous-state write after a
    too-long answer or a dialogs reset (`writePreviousState`, after the batch's stores, writes `tooLongStoreAll`,
    `writePreviousState_refines`; a forum topic's reset, `topicReset_step`). TelegramCore runs them behind
    `ProvedHistoryWrites` (`Sources/State/CLAUDE.md`, "The proved history writes' switch"): the core path's fill commit,
    every dialogs answer's tops (the chat-list page, pinned chats, chat folders), the account reset and the replay's
    finalize under `.lean`; since phase C4b.2b also the old path's fill (`appliedSteps` with no guard: its range is the
    old path's own plan, trusted until phase H) and the reply-thread opener's close (`writeThreadClose`, proved a fill's
    close, `writeThreadClose_same`). The value is fixed at launch by its switch (`ProvedHistoryWritesSwitch.swift`: the
    killswitch `ios_killswitch_disable_proved_history_writes`, its latch, the Debug Settings row); its default is
    `.lean` since C4b.2b's gate (the owner, 2026-12-15), so the app runs the proved writes and every
    `closeHistoryRange` it makes for a fill, the account reset or the reply-thread opener is a proved write's (the old
    path's fill range aside, above). **The Swift writers go one release after the first release with the proved writes as
    the default**: `.swift` and `.checked` with what only they use, the switch (`ProvedHistoryWritesSwitch.swift`) and the
    Swift side of test 6; until then the killswitch brings them back, and test 6 keeps them equal to the model and to the
    proved writes (`SyncCore/CLAUDE.md`). The revalidation of thread and tag views is the model's since C4b.2c
    (`history_revalidated_reachable` over every view the app revalidates; test 6 draws the core path's write,
    `syncCoreHistoryValidationWrite`). Pinned: `IndexMovesTests`, `IndexSideBySideTests`,
    `ProvedIndexRulesTests`, `ProvedIndexTrustedRowsTests` (PostboxTests); `HistoryClearTests`,
    `ProvedHistoryIndexSwitchTests`, differential test 5.

## Cost model

Requests per scenario, from the code and the harness's `requestNames`. Transactions only where counted.

- **Push, in order, chat state stored, referencing nothing unstored:** 0 requests
  (`testInOrderPushIsAppliedWithoutRequests`); transactions: the snapshot, the replay, and the notification read when
  the events are non-empty.
- **Push referencing data not stored:** the resolve stages of `finalStateWithChannelRecovery`, one after another, each
  retrying a transient error with the account's backoff until the server answers (invariant 12; M7b's Part 0), while
  `processBatch` holds the head: thread infos not stored yet
  (`getForumTopicsByID`, or `getSavedDialogsByID` for a monoforum, one per chat, in parallel; forums, monoforums and
  bots with topics; none for a topic an answer of the batch carried in full, "Forum topics an answer carries" below); reply targets and other referenced messages (`messages.getMessages` or `channels.getMessages`, one
  per chat and kind, in parallel), then unknown custom emoji (`getCustomEmojiDocuments`, 100 ids each, in parallel) and
  the thread-info stage again, which asks for the same missing infos (C10); stories not stored (`getStoriesByID` per
  chat, up to 100 ids each, in parallel); chat infos ("Peers needing chat info" below).
- **Applied qts, online:** +1 `messages.receivedQueue` per distinct non-zero qts. **Delivery-report ids:** +1
  `messages.reportMessagesDelivery` per peer. **Emoji game info:** +1 Postbox write.
- **Common pts/qts/seq hole:** the prefix, a 2.0 s `gapWait` (0.05 s in the harness), then one getDifference chain;
  groups pushed meanwhile dropped (Q5).
- **`.reset` group, CHANNEL_PRIVATE poll, discarded batch, refused replay:** one getDifference chain at once (a
  discarded batch still opens its replay transaction).
- **Peers needing chat info:** +1 `messages.getPeerDialogs` for all of them.
- **Fetched reply targets and referenced messages** (`resolveAssociatedMessages`): +1 Postbox transaction that passes
  them through the record of recent deletions and edits, timed from when the requests went out (M7b's D6, the owner's
  P1 ruling, both paths); answers older than the record keeps one are fetched again.
- **A chat's banner or map shows another person's live location not updated for 5 minutes** (indefinite, or more than
  15 minutes left; `liveLocationMessageIdsToRevalidate`): +1 Postbox transaction that reads the chat and the stored
  versions, +1 `messages.getMessages` or `channels.getMessages` for the chat's stored ones, then +1 Postbox transaction
  that applies the answer as a history fill's confirmation (invariant 14). One refetch serves every banner and map
  showing the message, and it is asked again no sooner than 5 minutes after the last one ended
  (`LiveLocationRevalidations`); one that no banner or map shows any more is cancelled, and the next to show the
  message asks at once. A transient failure sends the request again, 0.2 s later than the time before and at most 5 s
  apart, while a banner or map shows the message (invariant 12); a definite one is logged and ends the refetch.
- **Remote read of a user or basic group** (`updateReadHistoryInbox` without `top_msg_id`, which goes to `readThread`):
  + a read-state validation (Postbox keys it by chat, so one per chat while it is pending), because the replay
  compares the update's pts with the stored pts before `applyStateAdvance` moves it (R3):
  `setNeedsIncomingReadStateSynchronization`, then `managedSynchronizePeerReadStates` (`synchronizePeerReadState`)
  sends `messages.getHistory` (limit 1), then, when that returns a message, `messages.getPeerDialogs`, and applies the
  answer as a `custom` operation.
- **Channel gap or unknown channel state in a push:** +1 `getChannelDifference` per channel, in parallel, retried
  without limit while `processBatch` holds the head; then the resolve stages (thread infos not stored yet, for forums,
  monoforums and bots with topics; reply targets, emoji, stories, `getPeerDialogs`), retried as above; no gap wait
  (`testChannelPtsGapPollsChannelDifference`).
- **Channel to recover from a difference:** one `getPeerDialogs` per channel, asynchronous, plus its resolve
  (`testUpdateForChannelWithoutStateInDifferenceResetsChannel`: `[getDifference, getPeerDialogs]`); inline: one for all.
- **Forum topics an answer carries:** `updates.difference`/`differenceSlice`, `updates.channelDifference`/
  `channelDifferenceTooLong` and `messages.dialogs`/`dialogsSlice`/`peerDialogs` carry `topics`.
  `threadDataOfFullForumTopics` keeps the full ones, keyed by the topic's own `peer` (not a deleted one, which names no
  chat; not a `short` one, flags.5, which has no top message, read marks or counters; not one with `title_missing`,
  flags.7). The state keeps them in `AccountMutableState.answerForumTopics` (`addAnswerForumTopics`: the difference,
  `pollChannel`'s answers, `resetChannels`' dialogs), the chat list in `FetchedChatList.answerThreadInfos`. A thread
  info `resolveForumThreads` finds missing is taken from there (a `.ResetForumTopic`, or `threadInfos`) and not
  requested (`AnswerForumTopicsTests`). Every carried topic, `short` and `title_missing` ones too, then refreshes an
  info already stored (`refreshStoredForumTopics`: title unless missing, icon, ownership, date, author, closed and
  hidden; counters, read marks and notification settings stay), and a `forumTopicDeleted` drops the stored info of the
  chat the answer is about, or of the one chat the answer's messages and topics give that id
  (`ChatListForumThreadsTests`). `resolveMissingPeerChatInfos`' `peerDialogs` runs after the thread resolve, so its
  full topics are stored directly (`.ResetForumTopic`).
- **`pollStateUpdateCompletion`:** 1 `help.test` each time the barrier reaches the head alone; it holds the head.
- **Launch / `reset()`:** 1 getDifference chain; without an inner state, first 1 `updates.getState` (the old path),
  or on the core path the first launch's batch (M8b: `updates.getState` and two `getDialogs`, the root's and the
  archive's, chained to it, one round trip), before that chain.
- **Long offline within `pts_total_limit`:** one getDifference per slice, each with its own snapshot, resolve, replay.
- **`stateChangedMeanwhile` / refused difference replay:** +1 getDifference at once, no backoff (Q6).
- **`differenceTooLong`:** at least 4: getDifference, `getDialogs` + `getPinnedDialogs`, the follow-up getDifference
  (`testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts`; no `getState`, unlike the audit's row). +1
  `getDialogs` per referenced folder (5 with the archive:
  `testResetDeletesTheStoredHistoryOfAnArchivedDialogWithoutATopMessage`); the ghost tail asks nothing. Two in a row: 7
  and a 1 s wait, each further one +3 and a doubling wait to 60 s
  (`testTwoDifferenceTooLongInARowResetTwiceThenFinish`). Answers older than 270 s: the whole fetch again after 1 s
  doubling to 60 s.
- **AUTH_KEY_DUPLICATED:** 1 getDifference. **Other getDifference/getState errors:** retried forever (0.2 s steps,
  5 s cap), holding the head (C5).
- **Extension:** 1 getDifference per call (date `Int32.max`), one call per slice, at most 15 s; differenceTooLong: 1
  request, nothing written, again on every push until the app resets; no inner state: 0; inline channel resets.
- **Opening an unjoined channel:** one transaction; one `messages.getHistory` (up to 100) per hole shown; after 1 s a
  `getChannelDifference` (from pts 1 without state), then one every `timeout ?? 30` s plus the round trip while a view
  stays open, each with `channels.getMessages` for every referenced reply target
  (`testViewPollStoresFetchedReplyTarget`) and a replay even when empty.
- **After a channel too long:** a fill of the previous-state hole; one `messages.getHistory(hash:)` per run of at most
  64 visible stale messages, plus `channels.getMessages` for missing ids.
- **The replay itself:** 0 requests; it may start 2 account-manager transactions, a nested Postbox transaction,
  `removeCachedResources` and `storeResourceData`, none awaited.

## Open issues

Left for the optimization task; each checked in the current code except where marked.

- **Q5** gap-wait drop: `absorbUpdateGroups` (`.gapWait`), `replace`, `runGapWait`; pinned as behaviour.
- **Q6** the restart arm re-polls with no backoff: `handleResult`.
- **Q7** the barrier sends `help.test` only when alone, calls subscribers only if the queue is empty after it, holds the
  head meanwhile: `runStateBarrier`.
- **Q8** `addUpdates` before the first `reset()` is dropped: `Impl.addUpdates`; pinned.
- **Q9** the reset context is dropped only at its replay's delivery (a cycle ending in between replays again), and
  `finishPollCycle` does not check the head, so `channelResetsEnded` can clear `isUpdating` while another poll runs. The
  AUTH_KEY_DUPLICATED half (a context that never completes) is documented on `ChannelResetCoordinator` as a known gap,
  not verified in code here.
- **Q10** `followUp` ignored on the difference paths and the reset replay (`AccountFinalState.FollowUp` doc).
- **Q4-order** newer poll events before the batch's older ones when a barrier or a prebuilt replay is queued (`replace`
  places both ahead of the carried deliveries; `insertEvents`).
- **C1** unverified asynchronous reset replay, outside the queue; **C4** `final` never read; **C5** getDifference,
  getState and the reset's chat-list requests retry forever while the poll holds the head (save the
  definite answers of invariant 12), and so does `pollChannel` on the push path (a view poll or the extension's channel
  poll retries outside the queue); **C6** `resetChannels` never retries and the coordinator clears every record
  regardless; **C7** the replay writes each channel's last pts, `invalidatedPts` and `synchronizedUntilMessageId`
  unconditionally, and the reset stores any differing pts, lower ones included (narrowed: `invalidatedPts` is raised
  with it; `fetchChatListHole` stores only a higher one, rule 31's R4); **C8** a too-long answer without a pts applies nothing; **C9** narrowed, the
  window remains; **C10** up to three `resolveForumThreads` passes per batch with a channel poll, each checking only
  stored thread infos (the old path; gone on the core path, M7b's A7).
- **D4** `pollChannel`'s own `other_updates` switch.
- **G3** nothing handles `updatePtsChanged` (`grep -rn updatePtsChanged Sources` is empty), so it falls into `default`;
  **G5** a peer requiring chat state without a peer or input dialog peer discards the batch
  (`resolveMissingPeerChatInfos`); **G6** the earliest date group's date filters the whole batch's typing; **G7** where
  interpretation runs (inside `network.currentGlobalTime`); **G8**
  `activeChannelsFromDifference`; **G9** the force unwrap in `initialStateWithPeerIds`.
- **#217** a chat whose stored peer cannot be named retries its read-state operation every 5 s for as long as the
  process runs (three Postbox read transactions a round on the old path, one on the core path; a timer per such chat;
  `failures` restarts at each launch), although a `userEmpty` user never gains an access hash:
  `SynchronizePeerReadStatesContextImpl`, and the core path's `.transient` from its executors. Waiting for the peer's
  record to change instead would keep it from giving up.
- **R3** `applyResetIncomingReadState` compares with stored pts that `applyStateAdvance` has not moved yet; **R4**
  scheduled and quick-reply adds re-add the whole batch per unstored message; **R5** `applyAddMessages` counts an
  incoming message equal to a forum topic's `maxKnownMessageId` as unread in that topic; **R7** the previous-state hole
  covers the batch's own lower messages; **R8** `deleteEphemeralMessages` walks every stored cloud message of the chat
  inside the replay.
- Confirm-before-delete (`followups.md`, "Parked review findings from the differenceTooLong work"): `stableVersion`
  moves on every `justUpdate` (`updateMessage`, a store over a stored message), a server write and a local attribute
  write alike, so it cannot tell them apart (embedded-media and group rewrites keep it): an answer message written
  locally while a fill's confirmation is in flight keeps its possibly stale content (`historyFillAnswerToStore`), and a
  candidate so written is left as it is (under a hole of its own when the server answered it as gone); each answer
  message already stored is rendered twice on a fill's candidate path
  (`getMessage` for `answerVersions` in `historyFillReconciliation`, again in `historyFillAnswerToStore`); a tag fill
  reads its candidates from the tag's date-ordered index (`messageIndicesWithTag`), so a message dated out of order with
  its stored neighbours (imported history) can be missed, and is then left unconfirmed, never deleted; a clear
  (`clearHistory`, with or without a time range, or a `removeAllMessagesWith…`) records every id it removes and
  `RecentlyDeletedMessages` keeps at most 10 000 ids and global ids, oldest dropped first, so a large clear pushes other
  chats' recent deletions out of the record for the rest of their 5 minutes.
- Another process's deletions and edits (2026-12-16, read in the code, not reproduced): the writers of fetched messages
  other than the history fills and revalidations (`ForeignFeedMark`, rule 14) go by the records of recent deletions and
  edits, which are this process's alone: the chat-list page's and pinned chats' tops, a topic list's and a channel
  reset's, the follow-ups' reply targets, the sparse list's calendar, the counters' fills. A message one of them fetched,
  deleted on the server after the answer and here by the notification extension before the store, comes back.
- A definite answer to a history fill's confirmation (decided 2026-10-24, owner: "Keep the hole"): its
  `messages.getMessages` (`retryRequest` in `confirmStoredMessages`) retries every error without limit, a definite one
  included (a `TL_` parse failure, FROZEN_METHOD_INVALID, MSG_ID_INVALID), although the fill's own request stops on such
  an answer (`historyFillRequestErrorIsDefinite`). The fill writes nothing until it answers, and
  `ManagedMessageHistoryHoles` never cancels a pending fill and starts no other for the same peer, thread and space, so
  that part of the chat stays loading for the session, with a request every 5 s, and again after a relaunch; a stuck
  preload fill keeps one of the preloader's three slots. Kept so on purpose: closing the hole would show candidates
  nobody confirmed as history, and nothing gives up (owner rule). It needs a definite answer to `getMessages` while
  `getHistory` works (a frozen account, if `getMessages` is blocked there: a question for the server team). The
  confirmation asks only `messages.getMessages` and skips any other id: channels never reconcile, and the reset deletes
  its ghost tail without asking.
- Topic lists (`managedForumTopicListHoles`, `_internal_requestMessageHistoryThreads`): `SAVED_DIALOGS_UNSUPPORTED` is
  an empty last page, so the list is complete (M5c's L-1, both paths, `TopicListFixesTests`; it was `.never()`, which
  left the fill, and a channel's topic reset combined with it in `ChannelPolling`, waiting for ever).
  `savedDialogsNotModified` is a page with nothing to write that keeps the boundary (M5c's L-2; it completed with no
  value, so the topic reset produced nothing; unreachable while the request sends no hash).
  A failed page is asked again while its entry is shown, after `forumTopicListRetryDelay` (200 ms per failure, at most
  5 s, the account machine's curve); disposing the entry ends it (M5c's L-3: a failure ended the fill for good while the
  entry stayed tracked, so the list stopped at that page until the view closed). Nothing gives up (owner rule).
  A page's top messages have their stories resolved (2026-11-06, the truth server's stories wait; the owner: "This is
  serious and needs to be resolved"; an approved change on both paths): a page stored each topic's top message without
  resolving the story it shows, so one no longer live (nothing else stores it) stayed unresolved until something else
  asked, a history fill of the chat. The old fill resolves them before the page is written (`resolveAssociatedStories`,
  as a history fill does; after the write, the page moving the hole's entry would cancel it); the core's commit
  registers what the page's messages reference as follow-ups in its transaction (`syncCoreRegisterReferences`, as the
  chat list's and the history's pages do). `testATopicListPagesTopMessageStoryIsResolved`. A channel reset's topics
  likewise on the core: its commits register follow-ups for the reset topic lists' top messages too
  (`syncCoreStoredMessages`; they were left out of `messagesFromOperations`), the old path resolving them inline already.
  `testAChannelResetsTopicTopMessageStoryIsResolved`. The same for a fill's unknown threads, both paths: the topic infos
  `resolveForumThreads` asks for carry their top messages, which `storeFetchedForumThreads` stores; their stories are
  resolved first (`resolveFetchedForumThreadsStories`; `testAResolvedThreadsTopMessageStoryIsResolved`, the old path's
  remaining truth-server cases, the monoforum's), and so does the thread-info retry (`managedForumThreadInfoRetries`,
  both paths; `testARetriedThreadsTopMessageStoryIsResolved`). And on the old path, a reset's topic lists: the reset
  resolved only its message operations' stories, while the replay stores the reset topic lists' top messages too
  (`applyForumTopicListResets`); with a monoforum's threads known, no thread info is asked, so nothing else stored
  them. `resolveAssociatedStories(state:)` now reads them as well (`testAMonoforumResetsTopicTopMessageStoryIsResolved`).
  The core's own thread follow-ups keep the owner's one-level rule: a
  follow-up's answer registers nothing further.
  Adding a saved-messages index view tracks its hole at once, as a forum's thread index view does (M5c's L-9, Postbox's
  `ViewTracker.addCombinedView`; it waited for the next transaction that changed something).
- A definite answer to the reset's own `messages.getDialogs` (decided 2026-10-24, owner: "getDialogs should retry
  forever"): `retryRequest` retries it without limit and, since the poll waits for the reset, a definite one stops the
  whole sync until the server answers otherwise. Kept so on purpose: without a chat list there is nothing to reset from,
  and nothing gives up (owner rule).
- Also: the intent of `addAsyncResetChannels`' `currentPts > pts` is unrecorded; a string `pts_total_limit`
  counts as absent; G2's edge cases (overlapping container, `seqStart == 0`) are treated as holes
  (`SeqContainerEdgeTests`); `ReplayRejection` is not passed up through `applyReplay`; the stage-5 replay had only a
  `-Osize` SIL pass (exit 0), not a release `Make.py build` (IRGen/LLVM); `currentIsUpdatingValue` could become
  `private(set)` behind a `beginPollCycle()`; `applyUpdatePeer` and `applyUpdateCachedPeerData`
  (`StateReplay+Peers.swift`) mark their closure `@escaping` although they only call it during the replay (the second
  inside `Transaction.updatePeerCachedData`'s non-escaping `update`); `addPollCompletion` and `removePollCompletion`
  keep their old names, though they add and remove a barrier's subscribers (`addBarrierSubscriber`,
  `removeBarrierSubscriber`).
- **Unread counters, the truth server's judgment before its final confirmation excuses whole chats**
  (`counterDrifted`, under "Unread counters" above): a chat with any event the app may rightly miss is not judged there,
  where the Lean counters world (`Model/CounterWorld.lean`) names the ids (its ghost `excused`) and judges the rest of
  the key. Its known members are judged only after the confirmation (`counterMembersWrong`). A delete or read of
  contents by global id of a message the app never stored leaves its id counted until the key's next confirmation on
  screen (the owner's ruling, 2026-11-13: such an id names no chat; pinned by
  `MessageCounterEventsTests.testAnAccountReadOfAnUnstoredIdIsDropped` and
  `MessageCounterWritesTests.testADeleteByGlobalIdOfAnUnstoredIdIsDropped`).
- **Unread counters, two drifts the counters world names** (`Model/CounterWorld.lean`, each excused there, so its
  theorems make no claim about them; each is real in Swift on both paths, repaired only by the key's next
  confirmation while it is on screen):
  - a write drops a hole while a member the server still counts is inside it, which becomes a known non-member
    (`uncovered`). Since plan 5 a write drops holes only at count 0 (Postbox's `write`), and a reset only when its own
    answer's members make up its count (`finishTransaction`): a count equal to known members learned at other times,
    one of them stale, keeps them, so a jump fills the hole first. What is left is a count already wrong, brought to 0
    by an excused event;
  - a known id with a push in flight when an equal count confirmed the key: the answer already reflects the push, which
    counts again when it is applied (`writePage`; the world row `equalInFlight`).

  Neither has been seen to be a drift of its own: with either excuse taken out of the model, 3,000 seeded sessions of 60
  steps and 500 of 150 keep the safety invariant after every step, and `uncovered` never names an id another excuse had
  not named already (an equal count needs a change that offsets the push, itself lost or in flight). Taking them out of
  the model needs the proofs to show it (the D5 and agreement steps that use them); not done.
- **Unread counters, confirmed means exact: what is left**: the target (the owner, 2026-11-14) is a client that,
  working as it should, stays in sync by itself, and where it lacks the information to, unconfirms the key and asks
  again; not a count allowed to be wrong by some bound. The forget rules (Unread counters, above) cover the losses the
  client can see. Left:
  - A push without a pts the server never delivered while the session stays unbroken: nothing signals it, and there
    is no time-to-live (the owner, 2026-11-14); the key is asked again when it next comes on screen or a getDifference
    cycle ends.
  - Losses that cancel (an increment and a decrement of one key, both lost): accepted (the owner, 2026-11-14).
  - The client's own drops of a channel's update without a pts (a gap wait, a replaced or discarded batch) forget
    nothing yet.
  - On the core path a channel's pts updates go to the channel machine's commit, so one batch giving a channel
    message's counter state both ways is not seen there (`batchOrder` sees the account's and the old path's), except
    for an edited message's `updateMessageReactions` that the channel's commit replays after the edit
    (`syncCoreReactionsOfEditedMessages`): that commit forgets the message's keys, as the old path's batch did.
  - The truth server still excuses a reorder across pushes (`reorderedCounterChats`, its swap fault): updates without a
    pts arrive in order within a session (the owner, 2026-11-14), so the fault models what the server does not do;
    turning it into a session reset is left.
  - The Lean counters world does not take the forget rules yet: its ghost `excused` still names what they cover, the
    row `wrongWhileConfirmed` (`Model/Tests/CounterWorldTests.lean`) still ends confirmed at 2 against the server's 4,
    and `counters_confirmed_exact` holds only with nothing excused. The model's next step: ordered pushes per key, a
    session-reset move, lost events by kind, and "confirmed, nothing on its way and nothing unseen ⇒ exact".
- **Unread counters, the UI half of "on screen" is checked on the simulator only**: a chat list's context follows its
  node's window (the navigation container and the tab bar remove a covered screen's node; split view keeps the list in
  the window, as it is on screen), a chat's its viewDidAppear and viewDidDisappear. On the simulator a launch asks the
  list's keys, a pushed chat hides them after 1 s and the pop asks them again, and a background of more than 1 s hides
  every context and the foreground asks again; not on a device, and not in split view.
- **The old path's chat list in the truth server:** since its steps run on the old path's targets too
  (`TelegramCoreTests`, on the proved index since C4a, and `TelegramCoreTestsSwiftIndex`, on the Swift rules), seeds 160
  (`wrongFolder` chat801: the app keeps it in the root list after an archive made elsewhere, among differenceTooLong
  resets and kills) and 231 (`wrongPinned`, as on the core path) fail there, the same on the code from before rule 31's
  writers; not investigated yet. Two more fail now and then, their origin not shown: seed 115 ends `counterDrifted` in
  two of four runs of 1–250 (user202's unseen reactions count 24, deleted locally a step before a differenceTooLong
  reset), seed 5 `wrongFolder` user202 in one. Seed 5 fails alone too, under either index rule set and more often under
  load (2026-12-12, 15 runs each at a load of about 20: Swift rules 2, Lean 0; at 100–240 on the Lean rules 4 of 14 and
  6 of 16). Seed 115 failed alone in one of six runs (the same
  `counterDrifted` user202 reactions, the core path passing) and not in a run of 100–115. On the
  core path seed 114 once ended `counterUnconfirmed` (forum 305's mentions) and not in two runs of its own.
  With the extension polling between steps (`TRUTH_EXTENSION=1`, a Postbox of its own since 2026-12-16, as the other
  process it is) seeds 1–250 pass on the old path, the core path and the one machine: its sessions are others than the
  ones above, so this says nothing about 54, 160 and 231. Its first run found the list of tables another process changes
  (`submodules/Postbox/CLAUDE.md`, "Another process's commit").
- Fixed: Q1, Q2, Q3, Q4, Q11, Q12, Q13, Q14, Q15, G1, G2, G4, G10, R1, R2, R6, C2, C3, C11.

## Changing state sync safely

```sh
python3 build-system/Make/Make.py … test … --suite sync                                  # every change to sync
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test        # TelegramCoreTests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-loop.sh 1 20 <outdir>  # 20 runs in a row
```

`--suite sync` (CLAUDE.md, "Running tests") runs the four TelegramCore targets (old path, core path, one machine, and
the old path on Postbox's Swift index rules, the killswitch's), the Lean core's
proofs (which every app build checks too, CI's included) and `#guard`s and the Lean runtime's tests; CI runs none of
the tests. `run-make.sh test` is `Make.py test --target //submodules/TelegramCore:TelegramCoreTests`, the old path alone.

- `StateSyncTestCase` runs the real manager over a temporary Postbox (`StateSyncFixture`) and a real `Network` talking
  to `ScriptedServer`: answers by `on(_:_:)` (one-shot, in order), `always`, `.hold` + `release(_:with:)`; pushes by
  `push(_:)`, or `pushInline(_:)` from a manager-queue callback to land at an exact queue position; `requestNames`,
  `requests`, `unscripted` to assert. `drainOperationQueue()` waits on a no-op custom operation (not in tests that watch
  where pushes land); `launchIdle` answers the launch poll; builders are in `StateSyncApi`.
- `STATE_SYNC_LOG=1` in the test environment prints TelegramCore's log.
- `tearDown` fails a test whose Postbox is still retained 5 s after `close()`: answer what it left in flight, or set
  `retainedPostboxAtCloseReason` when it does so on purpose.
- An ordering or runner change passes 20 consecutive full-suite runs (`run-loop.sh` checks the final "Executed N tests"
  line); a stall is a regression.
- Pin a behaviour by seeing the new test fail under a scratch break of the rule (a mutant), restoring by copy, and
  running the suite clean. Unit-test the value types directly; assert `requestNames`, stored state, `isUpdating.values`
  and notifications end to end. Secret-chat crypto is out of reach. Q5 and Q8 are still pinned as defects; a fix changes
  that one assertion in its own commit.
- TelegramCore is shared with Telegram-Mac: no UIKit or Display, public API changed in place, persisted encodings
  (PostboxCoding, FlatBuffers) byte-identical, warnings are errors (`-warnings-as-errors`).

**The truth server** (`Tests/StateSync/TruthServer/`) checks the app against a model of the server instead of scripted
answers. `TruthWorld` holds the account's chats, with account-wide and per-channel pts, in one of two shapes
(`TruthShape`): `.small`, three private chats, a basic group, a broadcast channel and a megagroup; `.large`, 129 chats
(more than a dialogs page) with a private chat and a channel of 300–400 messages (more than a history page).
`truthAnswer` answers what Telegram would:

- `getState`, `getDifference` (empty, slices, `differenceTooLong` past `pts_total_limit`, `updateChannelTooLong` for a
  channel the app has not been sent), `getChannelDifference` (empty, partial, too long);
- `getHistory` with Telegram's bounds (`min_id`/`max_id` exclusive, then `offset_id` and `add_offset`), `getMessages`,
  `channels.getMessages`, dialogs pages (by top date, id, then peer, as `offset_peer` names it) and pinned dialogs;
  an edited message carries its `edit_date`;
- the archive and the pinned order (M4, `TruthWorld.arrangeChatList`: up to two archived chats and two pinned ones,
  from a stream of their own): folder 1 lists the archived chats only, their dialogs naming it; the root list's first
  page starts with its pinned chats in their order, flagged pinned, and `getPinnedDialogs(0)` lists them. The archive
  and the pins never change in a session (an archived chat is muted, so a message leaves it there).

A session (`makeTruthSession(seed:shape:)`, 20 to 60 random steps) mixes:

- incoming messages, other-device sends, edits, deletions and clears;
- the app killed, launched and restarted, and long offline stretches;
- chats opened, opened at a message (an around-anchor fill) and scrolled up;
- dropped, duplicated and swapped pushes, failed requests, and fills and confirmations held across steps;
- with jitter (`TruthSessionDriver(jitter:)`), every answer and push 0–50 ms late
  (`ScriptedServer.deliveryDelay`), so pushes land while requests are in flight.
- the channels' own steps (M3 Task 9; from a stream of their own, so each seed's other steps are unchanged;
  `TRUTH_CHANNEL_STEPS=0` leaves them out): a view watching a channel or leaving it (on the core path
  `channelWatched`/`channelUnwatched`, nothing on the old path), the account leaving a channel and rejoining it
  (`TruthWorld.leftChannels`: its getChannelDifference and one-channel getPeerDialogs answer CHANNEL_PRIVATE, its posts
  are not pushed, getDifference names it too long no more), and a getPeerDialogs or CHANNEL_PRIVATE
  getChannelDifference failure. Partial channel differences come from the DEBUG limit of 2.
- the chat list's own steps (M4 Task 9; a stream of their own): the root list scrolled and the archive opened (one to
  three fills of their highest holes), a getPinnedDialogs failure. With the archive and the pins they are on for both
  paths' targets unless `TRUTH_CHAT_LIST=0` (`truthChatListOn`), and never in a session that flips paths. On the old
  path a page writes its channels' pts (C7), and holes the history below the top it writes (rule 31's R4).
- open views (a stream of their own, while hidden gaps are judged): a chat's view at the bottom opened or closed
  (`TruthOpenView`, two private chats, the basic group, the broadcast channel and the megagroup), kept open across
  steps and made anew around what it showed on a hole's update, as the chat's `applyHole` does; after it, from a stream
  of its own, a megagroup's comment thread opened or closed (`TruthThreadView`: the app's `.external(.thread)` view over
  `ReplyThreadHoleTracker`, which fills its holes as the open thread does, at the thread's newest comment when it
  opens; the thread's space is judged from then on too). The two streams draw last, over every other stream's steps,
  so the streams' own tests (`TruthWorldTests`' `…LeaveOtherSeedsAsTheyWere`) draw without them.
- topic lists (M5c Task 8; a stream of their own, on both paths' targets and in the flips unless `TRUTH_TOPIC_LIST=0`,
  in a world of `TruthShape.withTopicLists`: forum 305, apart from the megagroups the other steps act in, and the
  account's saved messages as `.selfUser`, each started from a stream of its own after every other chat): a forum's topic
  made (its root a `messageActionTopicCreate` service message), a message in a topic or in General (`reply_to` with
  `forum_topic`), a topic deleted with all its messages, another message deleted; a message saved from one of the first
  three users (`saved_peer_id`), a saved message or a whole saved dialog deleted; a topic list opened until its boundary
  is complete (the session runs `managedForumTopicListHoles` as the app does), a topic request's failure. The truth
  server answers `getForumTopics` (newest top first by the top's date, id, then topic; from the first below the offset;
  the channel's pts, not marked delivered), `getForumTopicsByID` (`forumTopicDeleted` for a topic it does not list),
  `getSavedDialogs` (`savedDialogs`, or `savedDialogsSlice` for a part) and `getSavedDialogsByID`; a forum's history and
  `channels.getMessages` answers carry their messages' `topics`. A topic's read ids are the highest id it ever held.
- read state (M6a Task 8; a stream of their own, on both paths' targets and in the flips unless `TRUTH_READ_STATE=0`, in a
  world of `TruthShape.withReadStates`, everything read at the start): the server keeps each chat's inbox and outbox
  marks and unread mark and each forum topic's mark (`TruthWorld.readMarks`; dialogs and topics answer them, unread the
  incoming messages above them). Steps: the app reads a chat up to a stored message through its own read
  (`_internal_applyMaxReadIndexInteractively`; a topic's local read needs an `AccountViewTracker` the harness has not,
  so none), a chat read elsewhere or its outbox read by the other side (its update pushed, or lost one time in four), a
  forum topic read elsewhere (`updateReadChannelDiscussionInbox`), a `readHistory` / `channels.readHistory` /
  `getPeerDialogs` / `readDiscussion` failure. The truth server answers `messages.readHistory` (the mark to the higher,
  one entry of the account's pts as `affectedMessages`, the pts and no count when nothing moved), `channels.readHistory`
  (no pts; a forum's topics are read up to it too, as a read elsewhere of the forum does), `markDialogUnread` and
  `readDiscussion`; a private chat's or basic group's read is in the account's log, so differences carry
  `updateReadHistoryInbox` / `Outbox`. The session runs `managedSynchronizePeerReadStates` and `managedThreadReadPushes`
  as `AccountTaskManager` does (the core path's manager feeds the core's read-state machine).
- the outbox (M6b Task 8; a stream of their own, on both paths' targets and in the flips unless `TRUTH_OUTBOX=0`, in a
  world of `TruthShape.withOutbox`): the server keeps the root list's pinned chats, the archive, each chat's draft
  (`TruthWorld.drafts`) and applies the app's deletions. Steps, before one step in four: the app pins or unpins a chat
  (`_internal_toggleItemPinned`), reorders its pinned chats (`_internal_reorderPinnedItemIds`), archives or unarchives a
  private chat or basic group (`_internal_updatePeerGroupIdInteractively`), sets or clears a draft (the entry queued
  and the state stored, as `setOpaqueChatInterfaceState` does), deletes stored messages for everyone
  (`deleteMessagesInteractively`), clears a private chat's or basic group's history (`_internal_clearHistoryInteractively`);
  the same made elsewhere (`updatePinnedDialogs` and `updateDraftMessage` pushed, never logged; an archive move an entry
  of the account's pts, `updateFolderPeers`, in pushes and differences; the push lost one time in four); a failure of
  one of the seven outbox requests, transient (500) or definite (400). The truth server answers
  `reorderPinnedDialogs` (force: the order's chats it has), `folders.editPeerFolders` (one `updateFolderPeers` entry for
  the chats that moved), `saveDraft` (plain text; empty clears), `messages.deleteMessages` / `channels.deleteMessages`
  (the ids it still has, `affectedMessages`) and `messages.deleteHistory` (everything up to `max_id`, offset 0; a chat left
  empty keeps its old top as a history-cleared top); dialogs carry the pinned flag and `folder_id`, no draft. The session
  runs the pinned chats' and grouped peers' loops as `AccountTaskManager` does and the drafts' and deletions' as
  `Account` does in the main app (on the core path each feeds the outbox machine). Not covered: chat-list filters (their
  own loop with the featured filters, deferred), viewed stories, installed stickers and saved GIFs (the world has none),
  pinned saved chats (in the world since decision 7, `TRUTH_PINNED_SAVED=1`), consume, the app log and the pulls (the
  read-alls are the counters machine's, which the counter sessions run).

The app starts as after a fresh login (an archived chat in the archive) and fills its chat list's first hole at each
launch. A fill on the core path is the hole shown to the chat-list machine (`showChatListHoles`) until the store no longer
has it, as `ManagedChatListHoles` shows its views' holes; on the old path `fetchChatListHole`. Opening a channel polls it
(`pollChannelOnce` on the old path, `channelOpened` on the core path, the channel machine's sighting and poll). Every
settle waits for the channel machine too on the core path (not its timers: a watched channel always has one).
`converge()` rejoins every channel, relaunches, polls every channel to the server's pts (on the core path waiting for
its retries' timers too), fills the chat list's holes, the archive's and every chat's, and runs the app's channel
revalidation (`HistoryViewStateValidationContexts`, fed views as `AccountViewTracker` feeds them). `compare()` then
reports:

- missing, ghost and stale messages;
- the chat list: a chat the server lists that the app does not, a wrong top message, a chat listed by a message the
  server does not have, a chat in the other list (root or archive) than the server's, the root list's pinned chats not
  the server's in its order;
- the topic lists (M5c), each opened until complete by `converge()`: a topic the server lists that the app's list does
  not, or lists by another top; on the core path's target alone (not in a flip), a topic the server deleted before a
  sweep of the list from the top that completed (the old path never removes one, L-6), and a stored topic's read id
  that went down (sampled after every step, L-5);
- read state (M6a), once `converge()` has waited for every read-state operation and queued thread read to drain: a chat's
  stored inbox mark above the server's over a message the server still has unread (a local read lost; a read of messages
  since deleted or cleared reads nothing); below a read the app was told for sure, by a difference or a
  dialog (a read's push is not counted: one arriving during an account pts gap is dropped, the open Q5; nor a topic
  answer's read, which a fill stores only for an unknown topic), as its outbox mark; a forum topic's stored mark above
  the server's; and, sampled after every step on both paths, a stored mark that went down over a message it reads (a
  server read state with nothing unread above its lower mark replaces the local one by design,
  `localReadMarkIsAheadOfServer`);
- the outbox (M6b), once `converge()` has waited for the operation logs its steps queue to empty (pinned chats, grouped
  peers, drafts, cloud deletions; on both paths, a definite answer drops its entry too): `changeLost`, a local change
  the server does not have though it is the newest change of its key (a chat's pinning, folder, draft; the whole order
  for a local reorder that is the newest pinned change) and no definite answer refused a request that could carry it, or
  a message the app deleted or cleared that the server still has. Rulings (flag only real losses): a pin is read as the
  pinned tag's three-way merge reads it, against the queued entry's base (a pin the base already held, an unpin of a
  chat it did not, is no change of the app's: the server's own state of the chat stands); a later archive of the chat,
  here or elsewhere, supersedes a pin (archiving unpins, on the server and in Postbox), and so does an archive the
  server ends with (a pin made before the app was told of an archive made elsewhere); a local reorder is judged as the
  merge makes it (`mergedPinnedItemIds`): the reordered chats keep their local order and every one is on the server,
  unless unpinned elsewhere as its newest pin change before the reorder (the merge's remote removal), archived later or
  archived at the end, while the server keeps the chats it pinned meanwhile; a local change is clocked before the app makes it (a loop can send
  and a definite answer refuse its entry before the step records it). A change made elsewhere is judged where the app is
  told it for sure: a folder by `wrongFolder` (the account's pts), the pinned order by `wrongPinned` only after a
  `getPinnedDialogs` answer and with no pinned request refused; a pinned order's or a draft's push is not (the open Q5,
  as a read's push), so a draft made elsewhere is not judged. A refused change is excused in `wrongFolder`, in the
  missing messages (a chat's, an opened thread's and an opened pinned list's), in a chat's top (`wrongTop`) and in a refused clear's history-cleared message (`stale`); a chat
  listed by its draft's time with no message (Postbox's pseudo id 1) counts as listed with no message. Steps pin only a
  chat the app lists (not `notIncluded`) and outside the archive, and record an archive only when the app's folder moved.
  The
  outbox is not part of `channelWorkSettled`: its delays and backoffs are timers, and the old path's loops are not
  awaited by a settle either, so both paths settle alike and only `converge()` drains it.
- unanswered requests and no convergence (a fill or poll that never answers is reported at once).

A hidden gap (`hiddenGap`, rule 31) is judged after every step, not only by `compare()` (`judgeHiddenGaps`; on unless
`TRUTH_HIDDEN_GAP=0`): in every chat's main history and every thread and pinned list the session opened, a server
message below the app's newest stored one of the space, neither stored nor under a hole of the space; and in every open
view, a server message between two it shows that it does not show. The app's own deletions and clears, pending or
refused, and the channels the account left are excused; each gap is reported once, at the step that made it.
`TRUTH_VIEW_TRACE=1` prints, after every step, each open view's emissions during it and its chat's stored ids, main
holes and anchor.

Validation pending (below a channel's `invalidatedPts`) is reported only when the revalidation did not run.

The suite runs the fixed sessions, each fault on its own, a large account's reset, seeds 1–25 and three jittered
seeds. Long runs take seed ranges; `TRUTH_SHAPE=large` and `TRUTH_TIMING=jitter` select the world and the timing:

```sh
bash docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh 1 250 /absolute/outdir 250
bash docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh 231 231 /absolute/outdir 1   # one seed alone
TRUTH_SHAPE=large TRUTH_TIMING=jitter \
    bash docs/superpowers/plans/2026-10-25-state-sync-truth-server/run-truth.sh 1 50 /absolute/outdir 50
```

They write `results.txt` (one `TRUTH seed=` line each) and `seed-<n>.txt` (a failing seed's steps, requests and
world). A chunk of 250 seeds takes about 15 minutes. A change to state sync runs seeds 1–250 on the path it changes
(`TRUTH_TARGET=TelegramCoreTestsLeanSyncCore` for the core path) and each failing seed again alone, and compares with
the last run; no multi-hour run is a gate, and longer ranges and the large world are for investigations. A new failing
seed gets a shrunk test before its fix. The comparison with master, and every model ruling, is
`docs/superpowers/reports/2026-10-25-state-sync-truth-run.md`.

## Pointers

- `docs/state-sync-audit-2026-10.md`: the dated audit (issue ids, the original cost model).
- `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md` (design, Constraints) and
  `docs/superpowers/specs/2026-10-15-difference-too-long-design.md` (the differenceTooLong rules).
- `docs/superpowers/plans/`: the stage plans, kept as history.
- `docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`: what each stage parked.

The layer 234 integration keeps `updateChannelTooLong`'s last-message raise (Recovery requests) and the forum-topic
snapshots' refresh and deletions ("Forum topics an answer carries"); topic edits are `EditForumTopic`. News and agent
updates use their enabled Core API conditions on this branch. Generic request wrappers forward their inner response
parser without changing sync ordering.
