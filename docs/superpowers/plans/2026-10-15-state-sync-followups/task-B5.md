# Task B5: `Api.Update.peerIds` lists the peer of `updatePinnedForumTopics` (its G1 poll without the container's chats)

Area B. Plan order: area D, area A, then B1, B2, B3, B4, **B5**, then area C and E1. Machine-readable edits:
`tasks-B.json`, id `B5`. Controller ruling (2026-10-16) on C3's finding. Independent of every other task's anchors.
Apply: `... apply_task.py <repo root> B5 --tests`, run TelegramCoreTests (RED below), then `... B5 --prod` (GREEN).

## Goal

C3 found that `Api.Update.peerIds` has no `updatePinnedForumTopics` case, so a batch carrying that update does not
load the channel's peer, and the update's G1 poll finds the channel only when the container's `chats` carry it.
Without them `pollChannel` is never called: "can't poll channel ...: no peer found", and nothing is requested. List
the update's peer, so the stored channel is loaded and polled either way.

## Today (HEAD 2ffe3d39aa)

- `Api.Update.peerIds` (`UpdatesApiUtils.swift:403-500`): no case for `updatePinnedForumTopics` (`default: return []`).
- Its only consumer is `SyncSnapshot.swift`: the three peer collections (pushed groups `:8-30`, difference and
  difference slice `:175-220`), each of which only loads the stored peers into the batch's state
  (`transaction.getPeer`, `:384`).
- `UpdateInterpreter.swift:196-205`: without an order, a CHANNEL peer gets `requestChannelPoll` (a bot-forum user is
  skipped). `:1335-1341`: the poll needs `updatedState.peers[peerId]`, else it logs "no peer found" and sends nothing.
- `peerIdsRequiringLocalChatStateFromUpdates` (`SyncSnapshot.swift:81-84`) already lists the peer for the chat-state
  check, which is why no `messages.getPeerDialogs` is sent for a stored, included channel.
- Pinned by C3's `testPinnedForumTopicsForAChannelPollsItFromItsPts` with `chats` only.

## Design

- One case: `case let .updatePinnedForumTopics(data): return [data.peer.peerId]`, with or without an order (loading a
  stored peer is a read and sends nothing; the order path does not need the peer, and does not mind it).
- A bot-forum USER peer is loaded too, and still never polled (the poll site checks the namespace);
  `testPinnedForumTopicsForBotUserInDifferenceDoesNotResetIt` is unaffected (its difference carries the user in `users`
  already, so the peer was loaded before).
- A channel that is not stored still has no peer, so it is still not polled (nothing to poll with); the container's
  `chats` remain the way to bring a new one.
- **Order: B5 before C3.** C3 keeps its with-chats pin, which passes before and after B5; its test's doc comment and
  its page say that B5 covers the case without `chats`. B5 adds that test, RED before its one production line.
- Rejected: changing the poll to read the peer from Postbox directly (`pollChannel` works on the batch's state);
  adding `updatePinnedForumTopic` (singular): it is applied without a poll and its replay needs no state peer.

## Edits

1. `submodules/TelegramCore/Sources/State/UpdatesApiUtils.swift`, `Api.Update.peerIds`: after the
   `updateDeleteEphemeralMessages` case (the anchor, unique in the file), the `updatePinnedForumTopics` case.
2. New test file `submodules/TelegramCore/Tests/StateSync/PinnedForumTopicsPeerTests.swift`.

## Tests

`PinnedForumTopicsPeerTests.testPinnedForumTopicsWithoutChatsPollsTheStoredChannel`: a stored member channel at pts
50; `launchIdle()`; a pushed `updatePinnedForumTopics(peer: channel 337)` in a container without `chats`. After the
fix: exactly `[getDifference, getChannelDifference]`, the poll's payload from pts 50 (limit 2 in DEBUG), pts 50,
`isUpdating` `[true, false]`.

**Expected RED** (tests applied, production not; no new symbol): `XCTAssertEqual failed: ("["updates.getDifference"]")
is not equal to ("["updates.getDifference", "updates.getChannelDifference"]") - the channel was not polled: the batch
did not load its peer`, and the payload assertion (nil). The log shows "can't poll channel ...: no peer found".

## Full code

Generated verbatim from `tasks-B.json`, entry `B5`; `apply_task.py` applies exactly this.

### New test file `submodules/TelegramCore/Tests/StateSync/PinnedForumTopicsPeerTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// `updatePinnedForumTopics` without an order schedules a poll of its channel (G1, `requestChannelPoll`), and the
/// poll needs the channel's peer in the batch's state. `Api.Update.peerIds` (UpdatesApiUtils.swift) lists the
/// update's peer, so the batch's snapshot loads the stored channel even when the container carries no `chats`.
/// Until then only the container's `chats` brought it in (ChannelPollSiteTests pins that case); without them the
/// poll logged "can't poll channel ...: no peer found" and asked nothing.
final class PinnedForumTopicsPeerTests: StateSyncTestCase {
    /// The `updates.getChannelDifference` `pollChannel` sends for broadcast channel `channelId` (access hash 1, as
    /// `seedChannel` stores it) from `pts`. `pollChannel`'s limit is 2 in DEBUG builds, 100 otherwise.
    private func channelDifferencePayload(channelId: Int64, pts: Int32) -> Data {
        #if DEBUG
        let limit: Int32 = 2
        #else
        let limit: Int32 = 100
        #endif
        return Api.functions.updates.getChannelDifference(flags: 0, channel: .inputChannel(.init(channelId: channelId, accessHash: 1)), filter: .channelMessagesFilterEmpty, pts: pts, limit: limit).1.makeData()
    }

    /// A stored member channel at pts 50 is named by `updatePinnedForumTopics` in a container without `chats`: it
    /// is polled once, from 50.
    func testPinnedForumTopicsWithoutChatsPollsTheStoredChannel() {
        let channel = self.seedChannel(337, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 50)))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updatePinnedForumTopics(peer: StateSyncApi.peerChannel(337))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference], "the channel was not polled: the batch did not load its peer")
        let polls = self.server.requests.filter { $0.name == Name.getChannelDifference }
        XCTAssertEqual(polls.first?.payload, self.channelDifferencePayload(channelId: 337, pts: 50), "arguments: \(polls.first?.arguments ?? "none")")
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }
}
```

### Production replacement 1 in `submodules/TelegramCore/Sources/State/UpdatesApiUtils.swift`

Old:

```swift
            case let .updateDeleteEphemeralMessages(updateDeleteEphemeralMessagesData):
                return [updateDeleteEphemeralMessagesData.peer.peerId]
```

New:

```swift
            case let .updateDeleteEphemeralMessages(updateDeleteEphemeralMessagesData):
                return [updateDeleteEphemeralMessagesData.peer.peerId]
            case let .updatePinnedForumTopics(updatePinnedForumTopicsData):
                // Without an order the update schedules a poll of its peer (G1), which needs the peer in the batch's
                // state: listed here, the stored peer is loaded even when the container carries no chats.
                return [updatePinnedForumTopicsData.peer.peerId]
```


## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 466 tests and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+1 test in `//submodules/TelegramCore:TelegramCoreTests`.

## Risks

- One more Postbox read per such update in a batch's snapshot; no request.
- The server sending this update without `chats` decides how often the fix matters; either way the poll no longer
  depends on it for a stored channel.
- Owner rules: TelegramCore only, internal; no encoding change; no closure.
- **Revised in the G-B fix round (2026-10-16, review Important 1).** "Its only consumer only loads the stored peers"
  was wrong: `Api.Update.peerIds` also becomes `AccountInitialState.peerIds`, which `verifyTransaction`
  (`StateReplay.swift`) requires in the final state. A channel neither stored nor in the batch's `chats` made the
  replay refuse the batch ("missing peers"): on the difference path a refused replay polls again at once from the
  same pts (a getDifference loop with no delay), and a push with an order cost a getDifference. The case is out of
  `Api.Update.peerIds` again; `SyncSnapshot.swift` lists the peer of an `updatePinnedForumTopics` without an order as
  load-only (`loadOnlyPeerIdsFromUpdates`, the new `loadOnlyPeerIds` of `initialStateWithPeerIds`): loaded with its
  channel pts when stored, not verified. `PinnedForumTopicsPeerTests` gained the difference and the with-order push
  cases (+2 tests).

## Commit message

```
TelegramCore: updatePinnedForumTopics loads its channel for the G1 poll

Api.Update.peerIds had no case for updatePinnedForumTopics, so a batch did
not load the channel's peer and the update's channel poll found it only
when the container carried the chat; otherwise it logged "no peer found"
and asked nothing. The update's peer is listed now, so the stored channel
is polled either way.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
