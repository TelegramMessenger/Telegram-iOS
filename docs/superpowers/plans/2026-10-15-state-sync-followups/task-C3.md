# Task C3: pin the five untested requestChannelPoll sites and the explicit-poll dedup (G1)

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C3`. Revised 2026-10-16:
B5 (before C3 in plan order) lists `updatePinnedForumTopics`'s peer through a load-only peer set; this task's pinned-topics
test keeps its `chats` and its doc comment says so.

## Goal

One pushed-batch test per `requestChannelPoll` site that has none, and one for the deduplication between a
channel the batch polls explicitly and a site's request (followups, stage-7 parked findings: "G1 tests cover two of
the seven `requestChannelPoll` sites ... and have no dedup test").

## Today

- `Sources/State/Sync/UpdateInterpreter.swift:158-165` `requestChannelPoll` adds the key only when absent
  (`if case .none = channelsToPoll[peerId]`); `:167-173` copies `initialState.channelsToPollExplicitely` in first as
  `Optional<Int32>.none` values, so a later request for the same channel returns false.
- The seven sites: `:203` `updatePinnedForumTopics` without an order (channel peers only, whatever the state),
  `:222` `updateDeleteChannelMessages` with no state, `:257` `updateEditChannelMessage` with no state, `:282`
  `updateChannelWebPage` with a pts hole, `:287` `updateChannelWebPage` with no state, `:369` `updateNewChannelMessage`
  with no state, `:723` `updatePinnedChannelMessages` with no state. Tested: `:369`
  (`ChannelSyncCharacterizationTests.testUpdateForChannelWithoutStatePollsChannelDifference`, difference path
  `testUpdateForChannelWithoutStateInDifferenceResetsChannel`) and `:222`
  (`testDeleteForChannelWithoutStatePollsChannelDifference`); `:203` only for a bot USER, which must not be polled
  (`testPinnedForumTopicsForBotUserInDifferenceDoesNotResetIt`).
- `Sources/State/Sync/SyncSnapshot.swift:399-405`: a channel in `activeChannelIds` (`:34-52`: a member channel with
  a personal access hash in the batch's `chats` that the batch needs local chat state for) with no stored Cloud
  message, or not a member, is polled explicitly.
- `:1335-1340`: a batch's poll needs the channel's peer in the state; the load-only peer set
  (`Sources/State/UpdatesApiUtils.swift:403-500`) has no case for `updatePinnedForumTopics` at HEAD, so that update
  found the channel only through the container's `chats`. B5, earlier in plan order, adds the case: the stored
  channel is then loaded without `chats` too, and B5 pins that.

## Design

- Each test pushes one batch after `launchIdle()` and asserts exactly one `updates.getChannelDifference` with its full
  payload (`pollChannel`: flags 0, `channelMessagesFilterEmpty`, pts = local pts or 1, limit 2 in DEBUG, 100
  otherwise, as `ChannelSyncCharacterizationTests` writes it), then what the answer's replay stored.
- `updatePinnedForumTopics` carries the channel in `chats`, as the server sends it. The case without `chats` was a
  defect (the poll logged "can't poll channel ... no peer found" and asked nothing); B5 fixes it and pins it
  (`PinnedForumTopicsPeerTests`), so this task pins the with-chats case only, which passes before and after B5.
- The webpage hole is pinned separately because it is the one hole that goes through `requestChannelPoll` instead of
  `missingUpdatesFromChannels`.
- Dedup: a channel with no stored message, in the batch's `chats`, plus its own post with no `ChannelState`. Every
  `getChannelDifference` is answered (`server.always`), so a second poll shows in the log instead of stalling the
  batch on an unscripted (held) request.
- Rejected: one table-driven test over all sites. A failure must name its site, and the sites need different seeds
  (known pts vs none, `chats` or not).

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C3 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C3 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/ChannelPollSiteTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// G1, one test per `requestChannelPoll` site (`finalStateWithUpdatesAndServerTime`, Sync/UpdateInterpreter.swift)
/// that ChannelSyncCharacterizationTests does not cover, and the deduplication between the explicit poll of a
/// channel the batch names and a site's request. Each pushed batch polls the channel once, inside the batch's
/// operation (`pollChannel`), and the answer is replayed with the batch. The two covered elsewhere are
/// `updateNewChannelMessage` and `updateDeleteChannelMessages` for a channel without a `ChannelState`.
final class ChannelPollSiteTests: StateSyncTestCase {
    /// The `updates.getChannelDifference` `pollChannel` sends for broadcast channel `channelId` (access hash 1,
    /// as `seedChannel` stores it) from `pts`: 1 when there is no local pts. `pollChannel`'s limit is 2 in DEBUG
    /// builds, 100 otherwise.
    private func channelDifferencePayload(channelId: Int64, pts: Int32) -> Data {
        #if DEBUG
        let limit: Int32 = 2
        #else
        let limit: Int32 = 100
        #endif
        return Api.functions.updates.getChannelDifference(flags: 0, channel: .inputChannel(.init(channelId: channelId, accessHash: 1)), filter: .channelMessagesFilterEmpty, pts: pts, limit: limit).1.makeData()
    }

    /// Exactly one `updates.getChannelDifference` was sent, for `channelId` from `pts`.
    private func assertOneChannelPoll(channelId: Int64, pts: Int32, file: StaticString = #filePath, line: UInt = #line) {
        let polls = self.server.requests.filter { $0.name == Name.getChannelDifference }
        XCTAssertEqual(polls.count, 1, "log: \(self.server.requestNames)", file: file, line: line)
        XCTAssertEqual(polls.first?.payload, self.channelDifferencePayload(channelId: channelId, pts: pts), "arguments: \(polls.first?.arguments ?? "none")", file: file, line: line)
    }

    /// `updateChannelWebPage#2f2ba99f` carrying an empty web page for `channel_id`.
    private func channelWebPage(channelId: Int64, pts: Int32, ptsCount: Int32 = 1) -> Api.Update {
        return .updateChannelWebPage(.init(channelId: channelId, webpage: .webPageEmpty(.init(flags: 0, id: 1, url: nil)), pts: pts, ptsCount: ptsCount))
    }

    /// `updatePinnedForumTopics` without an order, naming a CHANNEL: the poll is scheduled whatever the local
    /// state, so a channel at pts 50 is polled from 50. The container's `chats` carry the channel, as the server
    /// sends it; without them the batch finds the stored channel through the snapshot's load-only peers (B5)
    /// (PinnedForumTopicsPeerTests pins that case).
    func testPinnedForumTopicsForAChannelPollsItFromItsPts() {
        let channel = self.seedChannel(331, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 50)))

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updatePinnedForumTopics(peer: StateSyncApi.peerChannel(331))
        ], chats: [StateSyncApi.broadcastChannel(id: 331, title: "C331")], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 331, pts: 50)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 50)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// `updateEditChannelMessage` for a member channel with a stored message but no `ChannelState`: the edit is
    /// not applied from the batch; the channel is polled from pts 1 and the edit arrives with the answer.
    /// Until G1 was fixed the edit was dropped with no request.
    func testEditForChannelWithoutStatePollsChannelDifference() {
        let channel = self.seedChannel(332, pts: nil, storedMessageId: 10)
        self.launchIdle()
        let edited = StateSyncApi.channelPost(id: 10, channelId: 332, date: self.baseDate, text: "edited")
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifference(pts: 51, otherUpdates: [
            .updateEditChannelMessage(.init(message: edited, pts: 51, ptsCount: 1))
        ])))

        self.server.push(StateSyncApi.updates([
            .updateEditChannelMessage(.init(message: edited, pts: 51, ptsCount: 1))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 332, pts: 1)
        XCTAssertEqual(self.fixture.message(self.messageId(channel, 10))?.text, "edited")
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// `updateChannelWebPage` with a pts hole (local 50, update 52 counting 1) schedules the poll through
    /// `requestChannelPoll` itself, unlike the other channel updates, whose holes go to
    /// `missingUpdatesFromChannels`: the channel is polled once from its pts.
    func testWebPageWithAPtsHolePollsTheChannelFromItsPts() {
        let channel = self.seedChannel(333, pts: 50, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 52)))

        self.server.push(StateSyncApi.updates([
            self.channelWebPage(channelId: 333, pts: 52)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 333, pts: 50)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 52)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// `updateChannelWebPage` for a member channel with no `ChannelState`: polled from pts 1, and the answer's
    /// pts is stored.
    func testWebPageForChannelWithoutStatePollsChannelDifference() {
        let channel = self.seedChannel(334, pts: nil, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 51)))

        self.server.push(StateSyncApi.updates([
            self.channelWebPage(channelId: 334, pts: 51)
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 334, pts: 1)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// `updatePinnedChannelMessages` for a member channel with no `ChannelState`: polled from pts 1, and the
    /// answer's pts is stored.
    func testPinnedMessagesForChannelWithoutStatePollsChannelDifference() {
        let channel = self.seedChannel(335, pts: nil, storedMessageId: 10)
        self.launchIdle()
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceEmpty(pts: 51)))

        // `pinned` (flags.0).
        self.server.push(StateSyncApi.updates([
            .updatePinnedChannelMessages(.init(flags: 1 << 0, channelId: 335, messages: [10], pts: 51, ptsCount: 1))
        ], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 335, pts: 1)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Deduplication. A batch whose `chats` carry a member channel the device has no message of puts it in
    /// `channelsToPollExplicitely` (SyncSnapshot.swift); the batch's own post for it, with no `ChannelState`,
    /// asks `requestChannelPoll` for the same channel. The channel is polled once, from pts 1. Every
    /// getChannelDifference is answered, so a second poll shows in the log rather than stalling the batch.
    func testExplicitlyPolledChannelWithAnUnknownStateUpdateIsPolledOnce() {
        let channel = self.seedChannel(336, pts: nil, storedMessageId: nil)
        self.launchIdle()
        let topMessage = self.fixture.transaction { transaction -> MessageIndex? in
            return transaction.getTopPeerMessageIndex(peerId: channel, namespace: Namespaces.Message.Cloud)
        } ?? nil
        XCTAssertNil(topMessage, "precondition: no stored message, so the batch's chats make it an explicit poll")
        let post = StateSyncApi.channelPost(id: 11, channelId: 336, date: self.baseDate + 2)
        self.server.always(Name.getChannelDifference, { _ in
            return .result(StateSyncApi.channelDifference(pts: 51, newMessages: [post]))
        })

        self.server.push(StateSyncApi.updates([
            StateSyncApi.updateNewChannelMessage(post, pts: 51)
        ], chats: [StateSyncApi.broadcastChannel(id: 336, title: "C336")], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getChannelDifference])
        self.assertOneChannelPoll(channelId: 336, pts: 1)
        XCTAssertNotNil(self.fixture.message(self.messageId(channel, 11)))
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }
}
```

Run:

```sh
source ~/.zshrc 2>/dev/null; python3 build-system/Make/Make.py --overrideXcodeVersion --cacheDir ~/telegram-bazel-cache \
 test --configurationPath build-system/appstore-configuration.json \
 --gitCodesigningRepository git@gitlab.com:peter-iakovlev/fastlanematch.git \
 --gitCodesigningType development --gitCodesigningUseCurrent --target //submodules/TelegramCore:TelegramCoreTests
```
(`STATE_SYNC_LOG=1` in the test environment shows TelegramCore's State log.)

Expected: GREEN at HEAD (G1 was fixed in stage 7; these pin it per site). A failing site test that shows no
`getChannelDifference` in the log means that site lost its poll; report it, do not edit production.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 485 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+6 tests (`ChannelPollSiteTests`).

## Risks

- The DEBUG/release limit split copies `ChannelSyncCharacterizationTests`; the tests build in DEBUG.
- The pinned-forum-topics test passes whether or not the container's `chats` reach the batch's peers before the poll
  (`finalStateWithUpdateGroups`, `SyncSequencing.swift:115-124`, the date groups): since B5 the snapshot loads the
  stored channel through the snapshot's load-only peers (B5).

## Commit message

```
TelegramCore tests: pin every requestChannelPoll site and the poll dedup (G1)

Five of the seven sites had no test: pinned-topics for a channel, edit, web
page with a hole or with no channel state, and pinned messages. Each pushed
batch polls the channel once, from its pts or from 1, and the answer is
replayed. A channel polled explicitly because the batch carries it is not
polled a second time for its own post.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
