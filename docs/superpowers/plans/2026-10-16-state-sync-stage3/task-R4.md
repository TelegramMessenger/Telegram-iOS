# Task R4: AccountMutableState's branch initializer drops the three lists branch() always passed empty

## Goal

The parked follow-up of the audit-R2 fix (`followups.md`, "R2 (stage 3)"): the full `AccountMutableState`
initializer takes `displayAlerts`, `dismissBotWebViews` and `joinChatWebViewDecisions`, and its only caller,
`branch()`, passes `[]` for all three since the audit-R2 fix. Remove the three parameters and their assignments; the
properties keep their declared `= []` defaults. ("R2" here is the audit issue, not task R2 of this plan.)

## Today (HEAD 9911eafe4a, `Sources/Account/AccountIntermediateState.swift`)

- `:239-241` `var displayAlerts: [(text: String, isDropAuth: Bool)] = []`, `var dismissBotWebViews: [Int64] = []`,
  `var joinChatWebViewDecisions: [JoinChatWebViewDecision] = []`.
- `:274` `init(initialState:operations:state:peers:apiChats:channelStates:peerChatInfos:referencedReplyMessageIds:
  referencedGeneralMessageIds:storedMessages:storedStories:sentScheduledMessageIds:readInboxMaxIds:
  storedMessagesByPeerIdAndTimestamp:namespacesWithHolesFromPreviousState:updatedOutgoingUniqueMessageIds:
  displayAlerts:dismissBotWebViews:joinChatWebViewDecisions:branchOperationIndex:)`, assigning the three at `:291-293`.
- `:297-303` `branch()`: `…, displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: [], branchOperationIndex:
  self.operations.count)`, with a doc comment explaining why the lists start empty (`merge(_:)` appends them whole).
- Callers of that initializer: `branch()` only. `git grep -n "AccountMutableState(" -- submodules` lists, besides it,
  four calls of the other initializer (`initialState:initialPeers:…`): `SyncSnapshot.swift:515`,
  `ChannelPolling.swift:38` and `:95`, `Tests/StateSync/BranchMergeTests.swift:14`.

## Design

```swift
init(initialState: AccountInitialState, operations: [AccountStateMutationOperation], state: AuthorizedAccountState.State, peers: [PeerId: Peer], apiChats: [PeerId: Api.Chat], channelStates: [PeerId: AccountStateChannelState], peerChatInfos: [PeerId: PeerChatInfo], referencedReplyMessageIds: ReferencedReplyMessageIds, referencedGeneralMessageIds: Set<MessageId>, storedMessages: Set<MessageId>, storedStories: [StoryId: UpdatesStoredStory], sentScheduledMessageIds: Set<MessageId>, readInboxMaxIds: [PeerId: MessageId], storedMessagesByPeerIdAndTimestamp: [PeerId: Set<MessageIndex>], namespacesWithHolesFromPreviousState: [PeerId: [MessageId.Namespace: HoleFromPreviousState]], updatedOutgoingUniqueMessageIds: [Int64: Int32], branchOperationIndex: Int)
```

`branch()` stops passing the three `[]`; its doc comment says the initializer leaves those lists at their empty
defaults. (R5 then retypes `namespacesWithHolesFromPreviousState` in the same signature; its anchors are written against
this task's output and do not overlap it.)

Why behaviour is identical: a stored property with a default value that an initializer does not assign holds that
default, so a branch starts with `[]` for each list exactly as when `[]` was passed. No other caller exists, so no
caller loses a value. The memberwise-looking initializer is internal, so no public API changes.

## Edits

`tasks-R.json` entry `R4`, 4 replacements in `AccountIntermediateState.swift`: the signature's tail
(`…updatedOutgoingUniqueMessageIds: [Int64: Int32], displayAlerts: …, branchOperationIndex: Int) {` becomes
`…updatedOutgoingUniqueMessageIds: [Int64: Int32], branchOperationIndex: Int) {`), the three assignments (anchored
between the `updatedOutgoingUniqueMessageIds` and `branchOperationIndex` assignments, because
`self.displayAlerts = displayAlerts` also occurs in `AccountFinalStateEvents.init` at `:996`), `branch()`'s doc comment,
and `branch()`'s call.

## Tests

None added. `BranchMergeTests` (both cases) and `BranchMergePushTests.testAlertInABatchThatPollsAChannelIsDeliveredOnce`
pin exactly this: what the parent held comes back once and what a branch added comes back once.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R4 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R4 --prod
git grep -n "displayAlerts: \[\], dismissBotWebViews" -- submodules   # no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+0: 505 (the count after R3).

## Equivalence checks

- The three properties are declared with `= []` (`:239-241`) and nothing else in the initializer assigns them.
- `git grep -n "AccountMutableState(" -- submodules`: every hit but `branch()` calls the other initializer
  (`initialPeers:`), so `branch()` is this initializer's only caller.
- `merge(_:)` is untouched; it still appends the three lists from the branch whole.

## Commit message

```
TelegramCore: AccountMutableState's branch initializer drops three lists

Since the audit R2 fix, branch() passed [] for displayAlerts,
dismissBotWebViews and joinChatWebViewDecisions, so that merge, which
appends them whole, does not repeat the parent's. branch() is the
initializer's only caller and the three properties default to [], so
the parameters go. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
