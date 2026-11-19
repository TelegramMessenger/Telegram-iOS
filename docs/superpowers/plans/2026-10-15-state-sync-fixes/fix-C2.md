# Fix C2 (channels group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `C2`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

Sync/ChannelPolling.swift builds `resolveAssociatedMessages(state: X) |> mapToSignal { resultingState in resolveAssociatedStories(state: X) }` at three sites:
- pollChannelOnce (:41-44, X = finalState)
- standalonePollChannelOnce (:98-101, X = finalState)
- resetChannels (:321-324, X = updatedState).

The closure ignores `resultingState`, so everything the resolve added is dropped:
- the reply targets and general referenced messages fetched with channels.getMessages or messages.getMessages (AddMessages .Random)
- the chats and users merged from those answers
- the ResetForumTopic ops and topic top messages that the inner resolveForumThreads(state:) (SyncResolve.swift:744-858) added for their threads.

The main path chains the result correctly (UpdateInterpreter.swift:1357-1359). It was repaired alone in 99fa059e08; the three sites regressed in 434e9dd22d.

Effects today:
- View poll (keepPollingChannel, for an open channel or discussion), NSE standalone poll and the default asynchronous reset (AccountStateManager.swift:662): the post is stored without its target, after a wasted channels.getMessages.
- Synchronous reset path (kill switch ios_disable_parallel_channel_reset_v2, and standalonePollDifference, which always passes asyncResetChannels: nil at AccountStateManager.swift:1437): finalStateWithUpdatesAndServerTime replaces its state with resetChannels' result (UpdateInterpreter.swift:1343-1345), and its own resolve (:1355-1357) fetches the same target again. The target is stored, but channels.getMessages is sent twice.

Pinned by ChannelSyncCharacterizationTests.testViewPollDropsFetchedReplyTarget (:131-150, `XCTAssertNil` at :148).

## Design

Pass `resultingState`, the closure's own parameter, to resolveAssociatedStories at the three sites. This is the main path's shape, and the shape resetChannels had before 434e9dd22d (`.single(resultingState)`).

Each oldText is anchored on a line that makes it unique: the enclosing `mapToSignal { (finalState, _, timeout) -> Signal<Int32|Never, NoError>` line, or the `resolveAssociatedMessages(... updatedState)` line. This is needed because `resolveAssociatedStories(... state: finalState)` occurs twice, and `... state: updatedState)` also occurs in pollChannel (:496).

Rejected alternatives:
- Stopping the poll and reset states from re-fetching targets that are already stored (a filter against Postbox inside resolveAssociatedMessages, or seeding storedMessages). This is a separate behaviour change; it is listed in risks.
- Extracting the resolve chain into a shared helper. That restructuring belongs to stages 3-6.

## Behaviour change

The view poll (pollChannelOnce), the NSE channel poll (standalonePollChannelOnce) and the asynchronous channel reset now replay what their resolve produced:
- Fetched reply and general targets are stored as AddMessages .Random. In replay only .UpperHistoryBlock counts as incoming, so they cause no notification and no unread change.
- The chats and users from those answers are stored.
- Topic infos resolved for the targets' threads (ResetForumTopic ops and topic top messages) are applied.

The request count on these paths is unchanged, because the fetch already happened. resolveAssociatedStories now sees the targets, so a target carrying story media can add one stories round trip (as on the main path).

On the synchronous reset path (kill switch, NSE standalonePollDifference), one channels.getMessages fewer is sent per reset whose top messages reference unstored messages, because the outer resolve finds them in storedMessages. What gets stored is unchanged.

No change to isUpdating, to verification (the replayed pts ops are identical), to timing apart from the possible stories request, or to persisted encodings.

## RED (before the production change)

Expected failures on HEAD, with the test commit applied and the production edit not yet made:
- testViewPollStoresFetchedReplyTarget, testStandaloneChannelPollStoresFetchedReplyTarget and testChannelResetStoresFetchedReplyTarget each fail exactly one assertion: XCTAssertNotNil on self.fixture.message(self.messageId(channel, 6)). The request log, payload, post and pts assertions pass.
- testSynchronousChannelResetRequestsReplyTargetOnce fails the requestNames XCTAssertEqual. Actual: [updates.getDifference, messages.getPeerDialogs, channels.getMessages, channels.getMessages]. Expected: [updates.getDifference, messages.getPeerDialogs, channels.getMessages]. Message 6 is stored either way, because the outer resolve fetched it again.

These are predictions from the code paths, not test runs. No RED run can hang: every scripted request is answered (the sync test uses always, so a second request is answered too), and the async-reset test deliberately does not drain the operation queue.

## Risks

- Targets that are already stored now get re-stored. pollChannelOnce and standalonePollChannelOnce start with initialStoredMessages = Set(), and the reset's initialStateWithPeerIds gets no referenced ids. So a reply to a target that IS in Postbox was fetched and dropped before, and is now fetched and re-stored: Postbox InsertExistingMessage -> justUpdate, which emits Remove+Insert ops on the target's view entry and replaces its attributes with the channels.getMessages copy. The main path pre-filters against Postbox and never does this. The fix is kept minimal as specified. The follow-up that removes both the re-store and the wasted request is a Postbox filter in resolveAssociatedMessages, or seeding the poll states via transaction.filterStoredMessageIds. That is a separate behaviour change with its own test (stored target -> no channels.getMessages).
- C1 interplay: the asynchronous reset replay (skipVerification: true) now also carries AddMessages(.Random), UpdatePeer and ResetForumTopic ops from the resolve. A C1 fix that filters stale per-channel writes must keep these.
- C10 interplay: the view poll's inner resolveForumThreads duplicates the ResetForumTopic ops that pollChannel (:496) already added. They used to be dropped with the discarded state and now reach the replay. They are harmless (idempotent) until C10 dedupes them.
- testSynchronousChannelResetRequestsReplyTargetOnce is the first harness test to drive the synchronous reset branch through pollDifference (finalStateWithUpdatesAndServerTime with shouldResetChannels and asyncResetChannels == nil); no existing green test covers that path. If it misbehaves on its first run, check that path, and the kill-switch seeding (which the test asserts as a precondition), before suspecting the three-line fix. The other three tests ride paths that existing green tests already traverse (flows 10 and 11).
- testChannelResetStoresFetchedReplyTarget waits for isUpdating == [true, false] and must not call drainOperationQueue: after the reset replay the queue may not start by itself (Q12). Teardown may then wait up to 5 s for the Postbox release; fixture.close()'s result is ignored, so this is not a failure. If Q12 is fixed first, the test's comment is slightly stale but the wait still holds.
- The standalone test uses the main-app fixture profile, although standalonePollChannelOnce is only called from the NSE in production. The function under test does not depend on the profile.

## Test edits applied by `apply_fix.py --tests`

### `testViewPollDropsFetchedReplyTarget` in `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

The test pinned C2 with `XCTAssertNil(message 6)`. After the fix the fetched target is stored, so the assertion becomes `XCTAssertNotNil`. The test is renamed testViewPollStoresFetchedReplyTarget and its doc comment rewritten, because the old name states the bug.

It also gains the payload check from followups.md: request 2 must be exactly channels.getMessages(inputChannel(303, accessHash 1), [inputMessageReplyTo(id: 11)]). inputMessageReplyTo names the REPLYING message, because ReferencedReplyMessageIds.targetIdsBySourceId values are source ids. The check stops "fetched then dropped" being confused with "answer not parsed".

The payload helper replyTargetRequestPayload is added right after the test; the three new tests use it too. requestNames is unchanged, because the fixed chain sends nothing more for a broadcast channel.

Leave two things as they are:
- docs/superpowers/plans/2026-10-14-state-sync-foundation/ChannelSyncCharacterizationTests.swift, a historical snapshot that still has the old name.
- StateSyncTestCase's doc list of pinned ids, which already says that a fix commit changes the pin.

Replace:

```swift
    /// Flow 11, pins C2. A view poll (pollChannelOnce, which keepPollingChannel restarts every `timeout`
    /// seconds) requests the reply target of a new post and then replays the state from BEFORE that
    /// resolution, so the fetched target is never stored. The target is requested although the snapshot
    /// could have known it (initialStoredMessages is empty in this path).
    func testViewPollDropsFetchedReplyTarget() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 303, date: self.baseDate + 2, replyToMessageId: 6)
        ])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 51, [
            StateSyncApi.channelPost(id: 6, channelId: 303, date: self.baseDate - 100)
        ])))

        let timeout = self.fixture.wait(pollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: channel, stateManager: self.stateManager, delayCompletion: false))
        self.drainOperationQueue()

        XCTAssertEqual(timeout, 30)
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference, Name.channelsGetMessages])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        // C2: fetched, then dropped.
        XCTAssertNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
    }
```

with:

```swift
    /// Flow 11, C2. A view poll (pollChannelOnce, which keepPollingChannel restarts every `timeout`
    /// seconds) requests the reply target of a new post and replays it with the post. The target is
    /// requested although the snapshot could have known it (initialStoredMessages is empty in this path).
    func testViewPollStoresFetchedReplyTarget() {
        let channel = self.seedChannel(303, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 303, date: self.baseDate + 2, replyToMessageId: 6)
        ])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 51, [
            StateSyncApi.channelPost(id: 6, channelId: 303, date: self.baseDate - 100)
        ])))

        let timeout = self.fixture.wait(pollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: channel, stateManager: self.stateManager, delayCompletion: false))
        self.drainOperationQueue()

        XCTAssertEqual(timeout, 30)
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference, Name.channelsGetMessages])
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, self.replyTargetRequestPayload(channelId: 303, replyingMessageId: 11))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        // C2: the fetched target is stored with the post.
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
    }

    /// The `channels.getMessages` a resolve sends for a reply target: `inputMessageReplyTo` names the
    /// REPLYING message, and the server answers with its target.
    private func replyTargetRequestPayload(channelId: Int64, replyingMessageId: Int32) -> Data {
        return Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: channelId, accessHash: 1)), id: [.inputMessageReplyTo(.init(id: replyingMessageId))]).1.makeData()
    }
```

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

Placement: Inside ChannelSyncCharacterizationTests, after the closing brace of the flipped testViewPollStoresFetchedReplyTarget and before the doc comment of `private func replyTargetRequestPayload` (which the pin flip adds). Separate each method with one blank line. gen.py checked that applying the flip and then this insertion reproduces /private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/9ae333e4-0d4b-4eb3-b1f1-7eacdf630830/scratchpad/fix-research/channel-resolve/fixed/submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift byte for byte.

```swift
    /// C2, the notification extension's channel poll (standalonePollChannelOnce): the view poll's chain,
    /// replayed directly rather than through the operation queue. The fetched reply target is stored with
    /// the post.
    func testStandaloneChannelPollStoresFetchedReplyTarget() {
        let channel = self.seedChannel(304, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 304, date: self.baseDate + 2, replyToMessageId: 6)
        ])))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 51, [
            StateSyncApi.channelPost(id: 6, channelId: 304, date: self.baseDate - 100)
        ])))

        // Completes after the replay transaction has committed.
        let _ = self.fixture.wait(standalonePollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: channel, stateManager: self.stateManager))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference, Name.channelsGetMessages])
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, self.replyTargetRequestPayload(channelId: 304, replyingMessageId: 11))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
    }

    /// C2, the channel reset after a difference (resetChannels on flow 10's default, asynchronous path):
    /// the reset's top message replies to a message the device does not have. The reset fetches the
    /// target and replays it with the top message.
    func testChannelResetStoresFetchedReplyTarget() {
        let channel = self.seedChannel(305, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 305, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 305, title: "C305")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(305), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 305, date: self.baseDate + 3, replyToMessageId: 6)],
            chats: [StateSyncApi.broadcastChannel(id: 305, title: "C305")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.channelsGetMessages, .result(StateSyncApi.channelMessages(pts: 60, [
            StateSyncApi.channelPost(id: 6, channelId: 305, date: self.baseDate - 100)
        ])))
        self.fixture.resetStateManager()

        // isUpdating turns false only after the reset has been replayed (flow 10). No drainOperationQueue:
        // after that replay the queue may not start by itself (Q12), so a drain could wait forever.
        self.isUpdating.wait { $0 == [true, false] }
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs, Name.channelsGetMessages])
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, self.replyTargetRequestPayload(channelId: 305, replyingMessageId: 15))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
    }

    /// C2 on the synchronous reset path (`ios_disable_parallel_channel_reset_v2`; the notification
    /// extension's standalonePollDifference always takes it): the difference's own resolve runs after
    /// resetChannels on the state resetChannels returned. While resetChannels discarded its resolve, that
    /// second resolve requested the same target again; now the target is requested once.
    func testSynchronousChannelResetRequestsReplyTargetOnce() {
        let channel = self.seedChannel(306, pts: 50, storedMessageId: 10)
        self.fixture.seedAppConfiguration(["ios_disable_parallel_channel_reset_v2": true])
        // The switch landed: pollDifference only asks whether the key is present.
        XCTAssertEqual(self.fixture.transaction { transaction -> Bool in
            return transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self)?.data?["ios_disable_parallel_channel_reset_v2"] != nil
        }, true)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 306, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(306), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 306, date: self.baseDate + 3, replyToMessageId: 6)],
            chats: [StateSyncApi.broadcastChannel(id: 306, title: "C306")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        // Every request for the target is answered, so a repeated one shows in the log instead of hanging.
        let target = StateSyncApi.channelPost(id: 6, channelId: 306, date: self.baseDate - 100)
        self.server.always(Name.channelsGetMessages, { _ in
            return .result(StateSyncApi.channelMessages(pts: 60, [target]))
        })
        self.fixture.resetStateManager()

        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs, Name.channelsGetMessages])
        XCTAssertEqual(self.server.requests.dropFirst(2).first?.payload, self.replyTargetRequestPayload(channelId: 306, replyingMessageId: 15))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 15)))
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 6)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
    }
```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/ChannelPolling.swift`

Replace:

```swift
        |> mapToSignal { (finalState, _, timeout) -> Signal<Int32, NoError> in
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: finalState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: finalState)
```

with:

```swift
        |> mapToSignal { (finalState, _, timeout) -> Signal<Int32, NoError> in
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: finalState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: resultingState)
```

### `submodules/TelegramCore/Sources/State/Sync/ChannelPolling.swift`

Replace:

```swift
        |> mapToSignal { (finalState, _, timeout) -> Signal<Never, NoError> in
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: finalState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: finalState)
```

with:

```swift
        |> mapToSignal { (finalState, _, timeout) -> Signal<Never, NoError> in
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: finalState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: resultingState)
```

### `submodules/TelegramCore/Sources/State/Sync/ChannelPolling.swift`

Replace:

```swift
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: updatedState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: updatedState)
```

with:

```swift
            return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: updatedState)
            |> mapToSignal { resultingState -> Signal<AccountMutableState, NoError> in
                return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: resultingState)
```

## Commit message

```
TelegramCore: keep resolveAssociatedMessages' result in channel polls and resets (C2)

pollChannelOnce (the view poll), standalonePollChannelOnce (the notification extension's
channel poll) and resetChannels handed the state from BEFORE resolveAssociatedMessages to
resolveAssociatedStories, so the reply targets fetched with channels.getMessages, the chats and
users that came with them and the topic infos resolved for their threads were thrown away. The
main path was repaired alone in 99fa059e08; these three regressed in 434e9dd22d. They now pass
`resultingState`, as the main path does.

On the synchronous reset path (ios_disable_parallel_channel_reset_v2, standalonePollDifference)
the difference's own resolve used to fetch the dropped target again; it is now requested once.

Tests: the view-poll pin is flipped (testViewPollStoresFetchedReplyTarget) and checks the
channels.getMessages payload; new tests cover the standalone poll, the asynchronous reset
(target stored) and the synchronous reset (target requested once).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
