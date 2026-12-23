# Fix R2 (events group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `R2`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

AccountMutableState.branch() (submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift:304-306) copies the parent's displayAlerts, dismissBotWebViews and joinChatWebViewDecisions into the branch. merge(_:) appends the branch's arrays whole (:347-349). Operations are handled correctly: they are merged only from branchOperationIndex (:318).

A pushed batch that must poll channels runs one pollChannel per channel on updatedState.branch() (UpdateInterpreter.swift:1331) and merges each result back (:1348). With K polled channels the parent's alerts therefore come back K+1 times. Consequences:
- K+1 alert controllers, or K+1 logout prompts for AUTH_KEY_DROP_.
- `.webView(url)` join decisions load the URL K+1 times.
- dismissBotWebViews is idempotent.

The producers (addDisplayAlert / addDismissWebView / addJoinChatWebViewDecision) are called only from UpdateInterpreter.swift (:436, :1178, :1180), before any branch exists. Nothing reads these fields on a branch: their only reader is AccountFinalStateEvents(state:) after the replay. The other merge site (AccountStateManager.swift:707, async channel resets) merges states built fresh by initialStateWithPeerIds, which start empty.

## Design

branch() passes `displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: []` instead of copying the parent's. merge() is unchanged. It now appends exactly what each branch added, which today is always nothing.

This follows the convention the struct already uses: every list that merge() appends whole starts empty in a branch (preCachedResources, insertedPeers and preCachedStories are not passed to the branch init), while copied fields merge idempotently (dicts/sets).

The long internal init keeps its three parameters, now always [] from branch(), to avoid refactoring. A doc comment on branch() states the rule.

Alternative (in risks): record the three counts at branch time and have merge append `dropFirst(count)`, like branchOperationIndex.

## Behaviour change

A pushed batch that polls channels delivers each popup service notification, bot web-view dismissal and join-chat web-view decision once instead of once per polled channel plus one. displayAlerts, dismissBotWebViews and joinChatWebViewDecisions each emit one copy, so there is one alert controller, one logout prompt and one external URL load. Nothing else changes: operations, stored state, requests and isUpdating are the same. The difference path does not merge branches and is unaffected.

## RED (before the production change)

Measured on HEAD (hand-linked bundle, 5 of 5 runs identical). testBranchesMergedBackDoNotRepeatTheParentsAlertsAndWebViewResults fails 3 times:
- :30 ("[\"alert\", \"alert\", \"alert\"]") is not equal to ("[\"alert\"]")
- :31 ("[1, 1, 1]") vs ("[1]")
- :32 ("[1, 1, 1]") vs ("[1]")
testWhatABranchAddsIsMergedOnce fails 4 times:
- :49 ["parent", "parent", "first", "parent"] vs ["parent", "first"]
- :50 [false, false, true, false] vs [false, true]
- :51 [1, 1, 2, 1] vs [1, 2]
- :52 [1, 1, 2, 1] vs [1, 2]
The harness test BranchMergePushTests.testAlertInABatchThatPollsAChannelIsDeliveredOnce fails once, at :81: ("[\"alert\", \"alert\"]") is not equal to ("[\"alert\"]"). That is the user-visible duplicate with one polled channel. Its controls (request log [getDifference, getChannelDifference], channel pts 52) pass on HEAD.
pinFlips is empty because no existing assertion covers branch/merge.

## Risks

- Alternative rejected: record the three counts at branch time and have merge() append `dropFirst(count)`, mirroring branchOperationIndex. It keeps a branch a faithful copy, which is safer if a future stage reads alerts on a branch, but costs three stored fields and three init parameters. Choose it instead if stage 3/4 (ChannelPollOutcome, ChannelResetCoordinator) needs a branch's alerts before merge.
- The three init parameters remain and are now always [] from branch(), which a reviewer may flag as dead. They are kept deliberately (no refactor in fixes).
- Frequency depends on how many channels a batch polls. A G1 fix that schedules more polls (the seven `channelsToPoll[peerId] = nil` sites) makes the pre-fix duplicate more frequent, so R2 should land with or before G1.

## New test files created by `apply_fix.py --tests`

### `submodules/TelegramCore/Tests/StateSync/BranchMergeTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// `AccountMutableState.branch()` and `merge(_:)`: a pushed batch that polls channels runs each poll on a
/// branch of the batch's state and merges every branch back. Pins R2: what the parent held when it
/// branched must come back once, not once per branch.
final class BranchMergeTests: XCTestCase {
    private func makeState() -> AccountMutableState {
        let initialState = AccountInitialState(state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1_700_000_000, seq: 10), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        return AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
    }

    private let channel = StateSyncFixture.channelPeerId(300)

    func testBranchesMergedBackDoNotRepeatTheParentsAlertsAndWebViewResults() {
        var parent = self.makeState()
        parent.addDisplayAlert("alert", isDropAuth: false)
        parent.addDismissWebView(1)
        parent.addJoinChatWebViewDecision(JoinChatWebViewDecision(peerId: self.channel, queryId: 1, result: .webView(url: "https://example.com")))

        let first = parent.branch()
        let second = parent.branch()
        parent.merge(first)
        parent.merge(second)

        XCTAssertEqual(parent.displayAlerts.map { $0.text }, ["alert"])
        XCTAssertEqual(parent.dismissBotWebViews, [1])
        XCTAssertEqual(parent.joinChatWebViewDecisions.map { $0.queryId }, [1])
    }

    func testWhatABranchAddsIsMergedOnce() {
        var parent = self.makeState()
        parent.addDisplayAlert("parent", isDropAuth: false)
        parent.addDismissWebView(1)
        parent.addJoinChatWebViewDecision(JoinChatWebViewDecision(peerId: self.channel, queryId: 1, result: .approved))

        var first = parent.branch()
        first.addDisplayAlert("first", isDropAuth: true)
        first.addDismissWebView(2)
        first.addJoinChatWebViewDecision(JoinChatWebViewDecision(peerId: self.channel, queryId: 2, result: .declined))
        let second = parent.branch()
        parent.merge(first)
        parent.merge(second)

        XCTAssertEqual(parent.displayAlerts.map { $0.text }, ["parent", "first"])
        XCTAssertEqual(parent.displayAlerts.map { $0.isDropAuth }, [false, true])
        XCTAssertEqual(parent.dismissBotWebViews, [1, 2])
        XCTAssertEqual(parent.joinChatWebViewDecisions.map { $0.queryId }, [1, 2])
    }
}

/// R2 end to end: a popup service notification in a pushed batch that also has a channel pts gap. The gap
/// is filled by one getChannelDifference on a branch of the batch's state.
final class BranchMergePushTests: StateSyncTestCase {
    func testAlertInABatchThatPollsAChannelIsDeliveredOnce() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        self.launchIdle()
        let alerts = self.fixture.observe(self.stateManager.displayAlerts)
        self.managerQueueRoundTrip()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 52, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 300, date: self.baseDate + 2),
            StateSyncApi.channelPost(id: 12, channelId: 300, date: self.baseDate + 2)
        ])))

        // `popup` (flags.0); no `inbox_date`, so nothing is stored in the service chat.
        let popup: Api.Update = .updateServiceNotification(.init(flags: 1 << 0, inboxDate: nil, type: "TEST_POPUP", message: "alert", media: .messageMediaEmpty, entities: []))
        self.server.push(StateSyncApi.updates([
            popup,
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 12, channelId: 300, date: self.baseDate + 2), pts: 52)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        // Control: the batch polled the channel once and applied what the poll returned.
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
        // R2: one alert, not the parent's plus one copy per merged branch.
        XCTAssertEqual(alerts.values.flatMap { $0 }.map { $0.text }, ["alert"])
    }
}

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift`

Replace:

```swift
    func branch() -> AccountMutableState {
        return AccountMutableState(initialState: self.initialState, operations: self.operations, state: self.state, peers: self.peers, apiChats: self.apiChats, channelStates: self.channelStates, peerChatInfos: self.peerChatInfos, referencedReplyMessageIds: self.referencedReplyMessageIds, referencedGeneralMessageIds: self.referencedGeneralMessageIds, storedMessages: self.storedMessages, storedStories: self.storedStories, sentScheduledMessageIds: self.sentScheduledMessageIds, readInboxMaxIds: self.readInboxMaxIds, storedMessagesByPeerIdAndTimestamp: self.storedMessagesByPeerIdAndTimestamp, namespacesWithHolesFromPreviousState: self.namespacesWithHolesFromPreviousState, updatedOutgoingUniqueMessageIds: self.updatedOutgoingUniqueMessageIds, displayAlerts: self.displayAlerts, dismissBotWebViews: self.dismissBotWebViews, joinChatWebViewDecisions: self.joinChatWebViewDecisions, branchOperationIndex: self.operations.count)
    }

```

with:

```swift
    /// A copy of this state for one channel poll, joined back with `merge(_:)`. `merge` appends the
    /// branch's operations from `branchOperationIndex` and its alerts, web-view results and pre-cached
    /// resources whole, so those lists start empty here: each merged branch would otherwise repeat the
    /// parent's.
    func branch() -> AccountMutableState {
        return AccountMutableState(initialState: self.initialState, operations: self.operations, state: self.state, peers: self.peers, apiChats: self.apiChats, channelStates: self.channelStates, peerChatInfos: self.peerChatInfos, referencedReplyMessageIds: self.referencedReplyMessageIds, referencedGeneralMessageIds: self.referencedGeneralMessageIds, storedMessages: self.storedMessages, storedStories: self.storedStories, sentScheduledMessageIds: self.sentScheduledMessageIds, readInboxMaxIds: self.readInboxMaxIds, storedMessagesByPeerIdAndTimestamp: self.storedMessagesByPeerIdAndTimestamp, namespacesWithHolesFromPreviousState: self.namespacesWithHolesFromPreviousState, updatedOutgoingUniqueMessageIds: self.updatedOutgoingUniqueMessageIds, displayAlerts: [], dismissBotWebViews: [], joinChatWebViewDecisions: [], branchOperationIndex: self.operations.count)
    }

```

## Commit message

```
TelegramCore: start a channel-poll branch without the parent's alerts (R2)

branch() copied displayAlerts, dismissBotWebViews and joinChatWebViewDecisions
into the branch and merge() appended the branch's arrays whole, so a pushed
batch that polls K channels delivered each popup K+1 times (K+1 logout prompts
for AUTH_KEY_DROP_, a join-chat web view loading its URL K+1 times). Nothing
reads these lists on a branch and nothing adds to them after branching, so a
branch now starts them empty, as it already does preCachedResources; merge()
appends what the branch added.

BranchMergeTests (unit) and BranchMergePushTests (a popup plus a channel pts
gap in one pushed batch) pin it.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
