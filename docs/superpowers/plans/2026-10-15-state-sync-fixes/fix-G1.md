# Fix G1 (gaps group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `G1`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

Sync/UpdateInterpreter.swift:151 declares `var channelsToPoll: [PeerId: Int32?] = [:]` inside `finalStateWithUpdatesAndServerTime`. Seven sites are meant to schedule a poll with no pts hint, and each writes `channelsToPoll[peerId] = nil` behind `if case .none = channelsToPoll[peerId]`: :188 updatePinnedForumTopics without an order, :208 updateDeleteChannelMessages with no ChannelState, :245 updateEditChannelMessage with no ChannelState, :273 updateChannelWebPage pts hole (logs first), :278 updateChannelWebPage with no ChannelState, :363 updateNewChannelMessage with no ChannelState (logs 'state unknown'), :717 updatePinnedChannelMessages with no ChannelState. A literal `nil` through the subscript is `Int32??.none`, which removes the key or never adds it. So the tail at :1296-1336 never sees these channels: no pollChannel on the push path, no resetChannels / asyncResetChannels on the difference path. Only :156 (`Optional<Int32>.none`, the channelsToPollExplicitely net) and :179 (`= channelPts`, updateChannelTooLong) insert. The result: for a member channel with a stored message but no ChannelState, posts, edits, deletions and pins are dropped with no request, whether pushed or delivered by a difference, and webpage pts holes are never polled. Pinned by ChannelSyncCharacterizationTests.testUpdateForChannelWithoutStateIsDroppedWithoutPoll (request log [getDifference], post nil, ChannelState nil). Introduced by a40ce690ee (2023-01-31), which turned `channelsToPoll.insert(peerId)` into `= nil` at all seven sites.

## Design

Add one local function, declared right after the dictionary: `@discardableResult func requestChannelPoll(_ peerId: PeerId) -> Bool`. If the key is absent it inserts `.some(nil)` with `channelsToPoll.updateValue(nil, forKey: peerId)` and returns true. If an entry already exists, in particular a pts hint from updateChannelTooLong, it keeps the entry and returns false. All seven sites call it, so the subscript-nil spelling no longer appears at any of them. The two sites that logged once per channel (webpage hole, 'state unknown') now log when it returns true, so their log frequency is unchanged. It is a nested func with no capture list, so it is not the Swift 6.4 `[weak]` closure-in-a-let shape. It is local to the function, so there is no API change. Rejected alternatives: (a) calling `updateValue` inline at all seven sites fixes the bug but leaves seven copies of a spelling that is one edit away from the bug; (b) a typed ChannelRecoveryRequests struct is stage 3's seam; (c) restricting the updatePinnedForumTopics site to channel peers is a behaviour choice beyond the fix (see risks); (d) converting the explicit loop at :155-157, which is already correct, would change no behaviour and is left alone to keep the diff minimal. Scripted answer for the flipped test: a pushed update for a channel with unknown state reaches pollChannel, which sends getChannelDifference from pts 1 (`pollPts = 1` when there is no ChannelState; limit 2 in DEBUG, 100 otherwise). The test answers channelDifference(pts 51, newMessages [post 11]), which stores the post and creates ChannelState (pts 51, synchronizedUntilMessageId 11); verification passes because the channel has no ChannelState in either the snapshot or the store. A channelDifferenceTooLong (what a large channel answers from pts 1) would also work, but it brings read-state resets and previous-state holes the test does not need.

## Behaviour change

Push path (processUpdateGroups, shouldResetChannels false): when a batch carries an update for a channel with no ChannelState, pollChannel now runs for that channel inside the batch's operation. It sends one updates.getChannelDifference(pts: 1, limit 100 in release, 2 in DEBUG), which holds the head of the queue for that RTT, as a gap poll already does. Its result is merged and replayed with the batch. ChannelState is created (pts, synchronizedUntilMessageId), and the posts, edits, deletions and pins come from the channel difference. A channelDifferenceTooLong answer stores the dialog's top messages, read state, invalidated pts and a previous-state hole. The pushed update itself is still not applied directly. An updateChannelWebPage pts hole on a known channel now polls from the local pts. updatePinnedForumTopics without an order now polls its peer on the push path and resets it on the difference path. Difference path (pollDifference, shouldResetChannels true): such channels are now reset. In the app this is the asynchronous reset: an invalidatedChannels record is persisted, one messages.getPeerDialogs is sent per channel, and the result is replayed unverified after the difference; isUpdating stays true until that replay, then significantStateUpdateCompleted fires. When parallel reset is disabled, and in the notification extension, the synchronous resetChannels runs inside the difference instead. Extra requests are bounded at one getChannelDifference or getPeerDialogs per affected channel per batch or difference. Channels with a ChannelState are unaffected, except at the webpage-hole site. No persisted encoding changes, and the log lines are unchanged.

## RED (before the production change)

testUpdateForChannelWithoutStatePollsChannelDifference (flipped): requestNames is [updates.getDifference] instead of [updates.getDifference, updates.getChannelDifference]; the second request's payload is nil; message 11 is nil (XCTAssertNotNil fails); channelState?.pts and ?.synchronizedUntilMessageId are nil instead of 51 and 11. The isUpdating assertion passes. The getChannelDifference script is simply never used, so drainOperationQueue returns at once. testDeleteForChannelWithoutStatePollsChannelDifference (new): requestNames is [getDifference]; message 10 is still stored, so XCTAssertNil fails; channel pts is nil instead of 51. testUpdateForChannelWithoutStateInDifferenceResetsChannel (new): no reset starts, so isUpdating reaches [true, false] as soon as the difference completes; then requestNames [getDifference] != [getDifference, getPeerDialogs], message 11 is nil and channel state is nil (the invalidatedChannels assertion passes). All three fail fast, with no held request and no crash: the payload check indexes with dropFirst().first, never [1].

## Risks

- Difference path: in the app, unknown-state channels in a difference now go through the asynchronous channel reset. That reaches C1 (the unverified replay can move pts and read state backwards), Q9 (reset-context races), Q12 (reset events queued without starting the queue) and C6 (no retry) more often. In the notification extension, and when ios_disable_parallel_channel_reset_v2 is set, the synchronous resetChannels runs instead, and it drops the reply targets it resolves (C2).
- Push path: a CHANNEL_PRIVATE/CHANNEL_INVALID answer to pollChannel returns success=false. That sets shouldPoll, drops the batch's events (Q4) and forces a getDifference. Any other error retries forever at the head of the queue (C5). Both already apply to gap polls; G1 adds seven more ways in, all for channels the account has no pts for.
- updatePinnedForumTopics carries an Api.Peer, which can be a bot-forum user. Push path: pollChannel cannot build an inputChannel, logs 'can't create inputChannel' and returns success, so it is a no-op. Difference path: the user is reset through messages.getPeerDialogs (read state, top message, notification settings, a previous-state hole, the forum topic list), and an invalidatedChannels record with a user peer id stays persisted until the reset completes. Alternative (owner decision): guard that one site with `peerId.namespace == Namespaces.Peer.CloudChannel`; the pre-2023 code it restores predates bot forums.
- The first pushed update for a channel with a stored message but no ChannelState now costs one getChannelDifference from pts 1. A large channel answers channelDifferenceTooLong, which works as a reset: it writes read state and a previous-state hole. This is the behaviour before 2023-01-31.
- The flipped test's `#if DEBUG` limit mirrors pollChannel's (2 vs 100). It assumes the test target and TelegramCore share the DEBUG define, which holds for Bazel dbg/opt and SwiftPM debug/release.
- testUpdateForChannelWithoutStateInDifferenceResetsChannel observes the async reset's completion through isUpdating and asserts the reset's stored result. The Q9 and Q12 fixes change that completion path, so their groups should run this test.

## Test edits applied by `apply_fix.py --tests`

### `testUpdateForChannelWithoutStateIsDroppedWithoutPoll` in `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

The test pinned the bug: no request, post dropped, no ChannelState. The correct behaviour is one getChannelDifference from pts 1 (the payload is asserted: channel 301, access hash 1, pts 1, pollChannel's limit) whose answer stores post 11 and creates ChannelState (pts 51, synchronizedUntil 11), with isUpdating untouched as for any push. Renamed to testUpdateForChannelWithoutStatePollsChannelDifference because the old name states the bug. The in-order control test testInOrderChannelPushIsStored is unchanged.

Replace:

```swift
    /// Flow 9, pins G1. An update for a member channel that has a stored message but no ChannelState is
    /// dropped, and no poll is scheduled: `channelsToPoll[peerId] = nil` on a `[PeerId: Int32?]` removes
    /// the key instead of adding one.
    func testUpdateForChannelWithoutStateIsDroppedWithoutPoll() {
        let channel = self.seedChannel(301, pts: nil, storedMessageId: 10)
        self.launchIdle()

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 2), pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertNil(self.fixture.channelState(channel))
    }
```

with:

```swift
    /// Flow 9, G1 (fixed). An update for a member channel that has a stored message but no ChannelState
    /// schedules a poll of that channel. In a pushed batch that is `pollChannel`: one getChannelDifference
    /// from pts 1 (there is no local pts) inside the batch's operation, whose answer is replayed with the
    /// batch. The pushed update itself is not applied, so the post comes from the answer. Until G1 was
    /// fixed, `channelsToPoll[peerId] = nil` on a `[PeerId: Int32?]` removed the key instead of adding
    /// one: nothing was requested and the post was dropped.
    func testUpdateForChannelWithoutStatePollsChannelDifference() {
        let channel = self.seedChannel(301, pts: nil, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, newMessages: [
            StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 2)
        ])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 301, date: self.baseDate + 2), pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        // `pollChannel`'s limit is 2 in DEBUG builds, 100 otherwise.
        #if DEBUG
        let limit: Int32 = 2
        #else
        let limit: Int32 = 100
        #endif
        XCTAssertEqual(self.server.requests.dropFirst().first?.payload, Api.functions.updates.getChannelDifference(flags: 0, channel: .inputChannel(.init(channelId: 301, accessHash: 1)), filter: .channelMessagesFilterEmpty, pts: 1, limit: limit).1.makeData())
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        let channelState = self.fixture.channelState(channel)
        XCTAssertEqual(channelState?.pts, 51)
        XCTAssertEqual(channelState?.synchronizedUntilMessageId, 11)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }
```

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/ChannelSyncCharacterizationTests.swift`

Placement: Inside ChannelSyncCharacterizationTests, immediately after the flipped testUpdateForChannelWithoutStatePollsChannelDifference (its last lines `XCTAssertEqual(channelState?.synchronizedUntilMessageId, 11)` / `XCTAssertEqual(self.isUpdating.values, [true, false])` / `}` are a unique anchor), separated by one blank line, and before testChannelTooLongInDifferenceResetsChannelAfterTheDifference.

```swift
    /// G1, another of the seven sites. A deletion for a member channel with no ChannelState schedules the
    /// same poll, and the deletion arrives with the channel difference. Until G1 was fixed the deletion was
    /// dropped with no request.
    func testDeleteForChannelWithoutStatePollsChannelDifference() {
        let channel = self.seedChannel(304, pts: nil, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, otherUpdates: [
            StateSyncApi.updateDeleteChannelMessages(channelId: 304, messages: [10], pts: 51, ptsCount: 1)
        ])))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateDeleteChannelMessages(channelId: 304, messages: [10], pts: 51, ptsCount: 1)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        XCTAssertNil(self.fixture.message(self.messageId(channel, 10)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// G1 on the difference path (`shouldResetChannels`). A difference that carries a post for a member
    /// channel with no ChannelState resets that channel; in the app that is the asynchronous reset of
    /// flow 10: one messages.getPeerDialogs, replayed after the difference. Until G1 was fixed nothing was
    /// requested and the post was dropped.
    func testUpdateForChannelWithoutStateInDifferenceResetsChannel() {
        let channel = self.seedChannel(305, pts: nil, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 11, channelId: 305, date: self.baseDate + 2), pts: 51)],
            chats: [StateSyncApi.broadcastChannel(id: 305, title: "C305")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.server.on(Name.getPeerDialogs, .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(305), topMessage: 11, pts: 51)],
            messages: [StateSyncApi.channelPost(id: 11, channelId: 305, date: self.baseDate + 2)],
            chats: [StateSyncApi.broadcastChannel(id: 305, title: "C305")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )))
        self.fixture.resetStateManager()

        // isUpdating stays true until the reset is replayed (flow 10).
        self.isUpdating.wait { $0 == [true, false] }
        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs])
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        let channelState = self.fixture.channelState(channel)
        XCTAssertEqual(channelState?.pts, 51)
        XCTAssertEqual(channelState?.synchronizedUntilMessageId, 11)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
    }
```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
    var channelsToPoll: [PeerId: Int32?] = [:]
    
    if !updatedState.initialState.channelsToPollExplicitely.isEmpty {
```

with:

```swift
    var channelsToPoll: [PeerId: Int32?] = [:]
    
    // Schedules a poll of `peerId` (a reset on the difference path) with no pts hint, unless one is
    // already scheduled; returns whether this call scheduled it. Not `channelsToPoll[peerId] = nil`:
    // on a `[PeerId: Int32?]` that assignment removes the key, so the seven callers scheduled nothing
    // from 2023-01-31 until G1 was fixed.
    @discardableResult
    func requestChannelPoll(_ peerId: PeerId) -> Bool {
        if case .none = channelsToPoll[peerId] {
            channelsToPoll.updateValue(nil, forKey: peerId)
            return true
        } else {
            return false
        }
    }
    
    if !updatedState.initialState.channelsToPollExplicitely.isEmpty {
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                    let peerId = updatePinnedForumTopicsData.peer.peerId
                    if case .none = channelsToPoll[peerId] {
                        channelsToPoll[peerId] = nil
                    }
```

with:

```swift
                    let peerId = updatePinnedForumTopicsData.peer.peerId
                    requestChannelPoll(peerId)
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) delete pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                            missingUpdatesFromChannels.insert(peerId)
                        }
                    }
                } else {
                    if case .none = channelsToPoll[peerId] {
                        channelsToPoll[peerId] = nil
                    }
                }
```

with:

```swift
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) delete pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                            missingUpdatesFromChannels.insert(peerId)
                        }
                    }
                } else {
                    requestChannelPoll(peerId)
                }
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                                Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) edit message pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                                missingUpdatesFromChannels.insert(peerId)
                            }
                        }
                    } else {
                        if case .none = channelsToPoll[peerId] {
                            channelsToPoll[peerId] = nil
                        }
                    }
```

with:

```swift
                                Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) edit message pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                                missingUpdatesFromChannels.insert(peerId)
                            }
                        }
                    } else {
                        requestChannelPoll(peerId)
                    }
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                    } else {
                        if case .none = channelsToPoll[peerId] {
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) updateWebPage pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                            channelsToPoll[peerId] = nil
                        }
                    }
                } else {
                    if case .none = channelsToPoll[peerId] {
                        channelsToPoll[peerId] = nil
                    }
                }
```

with:

```swift
                    } else {
                        if requestChannelPoll(peerId) {
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) updateWebPage pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                        }
                    }
                } else {
                    requestChannelPoll(peerId)
                }
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                    } else {
                        if case .none = channelsToPoll[message.id.peerId] {
                            Logger.shared.log("State", "channel \(message.id.peerId) (\((updatedState.peers[message.id.peerId] as? TelegramChannel)?.title ?? "nil")) state unknown")
                            channelsToPoll[message.id.peerId] = nil
                        }
                    }
```

with:

```swift
                    } else {
                        if requestChannelPoll(message.id.peerId) {
                            Logger.shared.log("State", "channel \(message.id.peerId) (\((updatedState.peers[message.id.peerId] as? TelegramChannel)?.title ?? "nil")) state unknown")
                        }
                    }
```

### `submodules/TelegramCore/Sources/State/Sync/UpdateInterpreter.swift`

Replace:

```swift
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) pinned messages pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                            missingUpdatesFromChannels.insert(peerId)
                        }
                    }
                } else {
                    if case .none = channelsToPoll[peerId] {
                        channelsToPoll[peerId] = nil
                    }
                }
```

with:

```swift
                            Logger.shared.log("State", "channel \(peerId) (\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) pinned messages pts hole \(previousState.pts) + \(ptsCount) != \(pts)")
                            missingUpdatesFromChannels.insert(peerId)
                        }
                    }
                } else {
                    requestChannelPoll(peerId)
                }
```

## Commit message

```
TelegramCore: poll channels whose state is unknown again (G1)

`channelsToPoll` is a `[PeerId: Int32?]`, so `channelsToPoll[peerId] = nil` removes the key
instead of adding one. Since a40ce690ee (2023-01-31) the seven sites meant to schedule a poll
with no pts hint scheduled nothing: posts, edits, deletions and pins for a member channel with a
stored message but no ChannelState were dropped, and updateChannelWebPage pts holes were never
polled.

All seven now call one local helper, `requestChannelPoll(_:)`, which inserts the key with
`updateValue(nil, forKey:)` unless a poll is already scheduled. A pushed batch polls such a
channel with getChannelDifference from pts 1; a difference resets it.

Tests: the flow-9 pin is flipped and renamed
(testUpdateForChannelWithoutStatePollsChannelDifference); new tests cover the deletion site and
the difference path (asynchronous reset).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
