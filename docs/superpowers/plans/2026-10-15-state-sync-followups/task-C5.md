# Task C5: pin Q4's event order under a barrier and Q9's polls during a pending channel reset

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C5`.

## Goal

1. Q4 delivery order (followups, stage-7 parked findings): queue a `pollStateUpdateCompletion` barrier before a push
   that forces a poll, and pin today's order of the two event batches and of the barrier.
2. Q9 window: two polls queued while one channel-reset context is pending give one replay and one event batch for
   the channel.

## Today

- Q4: `AccountStateManager.swift:1127-1137`: after a batch with `shouldPoll` (a `.reset` group) is committed, its
  events are inserted (`insertProcessEvents`, `:1609-1628`: before the first operation that is neither running nor
  `processEvents`) and then `replaceOperations(.pollDifference)` (`:550-604`) rebuilds the queue as
  `[pollDifference, pollCompletion (merged barrier), ..., processEvents (batch)]`. When the poll ends,
  `finishPollCycle` (`:800-813`) inserts the poll's events in front of the barrier; the barrier, not last, postpones
  itself to the end (`:1344-1349`); so the queue runs poll events, batch events, barrier. Without a barrier the batch's
  events run first (`PushCharacterizationTests.testResetInBatchCommitsAndDeliversEvents`).
- Q9: `addAsyncResetChannels` (`:627-708`) keeps one context per poll cycle; a channel already pending with the same pts
  is not reset again (`:640-650`). `finishPollCycle` only marks the context completable and merges events;
  `checkChannelOperationsCompletion` (`:710-796`) replays once every reset answered (the transaction at `:739`), then
  clears the context in the replay's delivery (`:774`). Pinned today: one poll ending into a pending context
  (`ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference`). Not pinned:
  further polls during the pending window.

## Design

- Q4 trace (the test asserts each step's outcome): launch poll held; barrier registered and a manager-queue round trip
  (so it is queued before the push); push `updateShortMessage` 101 plus a session reset, flushed, another round trip;
  release the launch poll empty. Queue `[pollCompletion, collect]`, the barrier postpones itself behind the collect,
  the batch commits 101 and forces poll 2, poll 2 brings 102 and ends. Expected: notifications `[[102], [101]]`, the
  barrier's value `[102, 101]`, requests `[getDifference, getDifference(pts 101), help.test]`, isUpdating
  `[true, false, true, false]`. The assertions document today's order (newer events first, Q4); stage 4 is expected to
  change them deliberately.
- Q9: `reset()` twice while the context's `messages.getPeerDialogs` is held: one poll runs, the other waits behind it;
  the first one's difference names the same channel again (`updateChannelTooLong`, same pts), the second is empty.
  Both end into the context: isUpdating stays `[true]`, no second getPeerDialogs, no significant update. Then the reset
  answers: one replay, `[[15]]` notified once, one significant update, isUpdating `[true, false]`, record cleared.
- Not forced: the exact double-replay window (a poll ending between the context's replay transaction and that
  transaction's delivery, `:739-786`). Only a poll that ends without a Postbox hop (AUTH_KEY_DUPLICATED) can land
  there, and only if its handler is enqueued on the manager queue after the context's completion handler and before
  the replay's delivery. `resetChannels`' tail (`resolveAssociatedMessages`, `resolveAssociatedStories`,
  `Sources/State/Sync/ChannelPolling.swift`) hops through Postbox transactions before its `deliverOn`, so the test
  cannot know when that handler is enqueued; a sleep-based version would be flaky. Recorded in the test's doc.
- Rejected for Q4: asserting the order the followups bullet phrases ("completes before the batch's notification"). The
  code completes the barrier after both batches; the test pins what the code does and says why.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C5 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C5 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/EventDeliveryOrderTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Where a replay's events land in the operation queue, pinned as it is today for the stages that move event
/// delivery (audit Q4 and Q9; parked review findings of the 2026-10-15 fixes).
final class EventDeliveryOrderTests: StateSyncTestCase {
    /// Q4 delivery order, today. A pushed batch that forces a poll (here a session reset) commits its replay and
    /// queues its events BEFORE the forced poll's `replaceOperations`, which puts the queued `pollCompletion`
    /// barrier before them. When the poll ends, its own events are inserted in front of the barrier, the barrier
    /// is postponed behind the batch's events, and so the newer events (the poll's 102) are delivered before
    /// the older ones (the batch's 101); the barrier, queued before the push, completes after both and carries
    /// their ids in delivery order. Without a barrier the batch's events run first (PushCharacterizationTests,
    /// flow 7). Pinned so that stage 4 changes the order on purpose.
    func testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))

        // The barrier is queued behind the running launch poll, before the push.
        self.server.on(Name.helpTest, .result(StateSyncApi.boolTrue()))
        let barrier = self.fixture.observe(self.stateManager.pollStateUpdateCompletion())
        self.managerQueueRoundTrip()

        // One batch behind the barrier: a message and a session reset, which forces a poll once the batch is
        // committed.
        self.server.push(StateSyncApi.updateShortMessage(id: 101, userId: 200, pts: 101, date: self.baseDate + 2))
        self.server.pushSessionReset()
        self.server.flush()
        self.managerQueueRoundTrip()
        // The forced poll brings a newer message.
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newMessages: [self.incomingMessage(102, from: 200, date: self.baseDate + 3)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            state: StateSyncApi.state(pts: 102, qts: 5, date: self.baseDate + 3, seq: 10)
        )))
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10))))

        barrier.wait { $0.count == 1 }
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getDifference, Name.helpTest])
        self.assertGetDifference(1, pts: 101, date: self.baseDate + 1, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 102)
        // Q4, today: the poll's newer event first, the batch's older one after it, each delivered once.
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 102)], [self.messageId(user, 101)]])
        XCTAssertEqual(barrier.values.first, [self.messageId(user, 102), self.messageId(user, 101)])
        XCTAssertEqual(self.isUpdating.values, [true, false, true, false])
    }

    /// Q9's window. While an asynchronous channel reset (the context `addAsyncResetChannels` builds) is pending,
    /// two more polls run: `reset()` twice, so one runs while the other waits. The first names the same channel
    /// again, which the pending context already has (no second messages.getPeerDialogs); neither ends the
    /// cycle, isUpdating stays true. When the reset answers, its replay runs once: one event batch for the
    /// channel's post, one significantStateUpdateCompleted, isUpdating false, the invalidated-channel record
    /// cleared. The poll that would make the context replay twice ends between its replay transaction and that
    /// transaction's delivery, which the harness cannot place deterministically (see the task page).
    func testPollsQueuedWhileAChannelResetIsPendingReplayItOnce() {
        let channel = self.seedChannel(302, pts: 50, storedMessageId: 10)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        let channelTooLong = StateSyncApi.difference(
            otherUpdates: [StateSyncApi.updateChannelTooLong(channelId: 302, pts: 60)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        )
        self.server.on(Name.getDifference, .result(channelTooLong))
        self.server.on(Name.getPeerDialogs, .hold)
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getPeerDialogs))
        // The launch poll has ended into the pending context.
        self.drainOperationQueue()
        XCTAssertEqual(self.isUpdating.values, [true])

        self.server.on(Name.getDifference, .result(channelTooLong))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        self.fixture.resetStateManager()
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 3))
        self.drainOperationQueue()
        XCTAssertEqual(self.isUpdating.values, [true], "a poll ended the cycle while the reset was pending")
        XCTAssertEqual(self.server.requestNames.filter { $0 == Name.getPeerDialogs }.count, 1, "log: \(self.server.requestNames)")
        XCTAssertEqual(self.significantUpdates.values.count, 0)

        XCTAssertTrue(self.server.release(Name.getPeerDialogs, with: .result(StateSyncApi.peerDialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerChannel(302), topMessage: 15, pts: 60)],
            messages: [StateSyncApi.channelPost(id: 15, channelId: 302, date: self.baseDate + 3)],
            chats: [StateSyncApi.broadcastChannel(id: 302, title: "C302")],
            state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate + 1, seq: 10)
        ))))
        self.isUpdating.wait { $0 == [true, false] }
        self.waitForNotification(of: self.messageId(channel, 15))
        self.drainOperationQueue()

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.getPeerDialogs, Name.getDifference, Name.getDifference])
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(channel, 15)]], "the reset's events were delivered more than once")
        XCTAssertEqual(self.significantUpdates.values.count, 1)
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 60)
        XCTAssertEqual(self.fixture.accountState()?.invalidatedChannels.count, 0)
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

Expected: GREEN at HEAD (both are characterizations). If the Q4 test fails, compare the observed order with the
trace above: if the trace was wrong, fix the assertions to the observed order and correct the doc comment in the same
commit, stating it in the commit body; never change production. If the Q9 test fails on the notification or the
significant-update count (a second replay), that is Q9's duplicate replay: wrap those two assertions in
`XCTExpectFailure("Q9: the channel-reset context replayed twice ...")`, keep the rest, and report it as an open issue.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 489 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+2 tests (`EventDeliveryOrderTests`).

## Risks

- The Q4 test relies on `collectUpdateGroups` with timeout 0.0 running after the barrier's postponement; both happen
  on the manager queue in the order traced.
- The Q9 test calls `reset()` (the outer `AccountStateManager.reset`) twice; each hops to the manager queue in order,
  and the first starts its poll synchronously, so the second appends behind it.

## Commit message

```
TelegramCore tests: pin Q4's event order under a barrier and Q9's pending window

With a pollStateUpdateCompletion queued before a push that forces a poll, the
poll's newer events are delivered before the batch's older ones and the barrier
completes last (today's order, Q4). Two polls during a pending channel reset end
into it: one getPeerDialogs, one replay, one event batch (Q9's window).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
