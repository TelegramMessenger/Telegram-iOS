# Task C2: pin in-batch pts/qts order, the own-presence processEvents and the qts acknowledgement

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C2`.

## Goal

Pin three behaviours of pushed batches before the seam work moves them (followups, "Harness and pins"):

1. A batch carrying its pts updates out of order is applied in pts order; the same for qts.
2. A batch whose only content is the account's own presence still queues a `processEvents` operation.
3. With `shouldKeepOnlinePresence` true, an applied qts is acknowledged with exactly one `messages.receivedQueue`.

## Today

- `Sources/State/UpdateGroup.swift:131-152` `ptsUpdates()` and `:154-174` `qtsUpdates()` sort by the range end
  (`:149`, `:171`); that sort is the only thing ordering a batch. `finalStateWithUpdateGroups`
  (`Sources/State/Sync/SyncSequencing.swift:30-77`) applies a pts/qts update only when `local == end - count` and no
  hole came before it in the batch.
- `Sources/State/Sync/StateReplay.swift:1301-1321` (`.MergePeerPresences`): an explicit presence of the account
  itself (`updateUserStatus` for the account user, `UpdateInterpreter.swift:742-743`) sets
  `delayNotificatonsUntil`. `Sources/Account/AccountIntermediateState.swift:965-967` documents that it and
  `updatedMaxMessageId` are read only by `isEmpty` (`:988`), which decides whether `insertProcessEvents` queues an
  operation (`AccountStateManager.swift:1609-1628`). A `processEvents` always delivers a (possibly empty) batch to
  `notificationMessages` (`AccountStateManager.swift:1296`): the only visible witness.
- `AccountStateManager.swift:442-480` `reset()` wires `combineLatest(shouldKeepOnlinePresence, appliedQtsPromise)
  |> distinctUntilChanged` to `messages.receivedQueue(max_qts:)` (`:472`); `processEvents` sets the promise from
  `events.updatedQts` (`:1241-1243`), which `AccountMutableState.updateState` sets when qts changes
  (`AccountIntermediateState.swift:482-487`). No test sends with `shouldKeepOnlinePresence` true today
  (`receivedQueue` appears only in `StateSyncApi` and a fixture comment).

## Design

- Pushes go through the scripted server; each test settles with two drains (the shape
  `PushCharacterizationTests.pushAndSettle` documents), so a regression fails on the request log instead of hanging.
- pts: notified ids are compared as a set with one delivery; their order inside the delivery is not the subject.
  qts: the order of the incoming encrypted operation log (`[6, 7]`) is asserted exactly: it is the direct witness of
  application order.
- Own presence: count deliveries before and after (the launch may or may not deliver), plus a control with another
  user's presence, which yields empty events and no operation.
- Ack: `server.always` answers `messages.receivedQueue` with `Vector<long>` (`[Int64]()`), so a repeat shows in the
  log; a duplicate push afterwards (skipped by the sequencer, G2) must not acknowledge again. The qts-order test
  doubles as the control: with the default `shouldKeepOnlinePresence` false nothing is acknowledged.
- Rejected: asserting `delayNotificatonsUntil` directly. It has no consumer; the queued operation is what a
  refactor of the events init could lose.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C2 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C2 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/PushOrderingPinTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// Pushed batches, pinned before the seam work rewrites how a batch is sequenced and how its events are built:
/// the in-batch pts and qts order (the sort lives only in `ptsUpdates()` / `qtsUpdates()`, UpdateGroup.swift),
/// the events term that queues a `processEvents` for an own-presence-only batch, and the qts acknowledgement
/// (`messages.receivedQueue`).
final class PushOrderingPinTests: StateSyncTestCase {
    /// Pushes `updates` and returns once the batch has run, and so has the gap wait and getDifference a hole
    /// would queue (PushCharacterizationTests.pushAndSettle explains why two drains). A batch that is applied
    /// queues nothing after it, and both drains return at once.
    private func pushAndSettle(_ updates: Api.Updates, file: StaticString = #filePath, line: UInt = #line) {
        self.server.push(updates)
        self.drainOperationQueue(file: file, line: line)
        self.drainOperationQueue(file: file, line: line)
    }

    /// The random ids queued for secret chat `chatId` (the incoming encrypted operation log), in queue order.
    /// The harness seeds no SecretChatState, so nothing decrypts them.
    private func queuedEncryptedRandomIds(chatId: Int64) -> [Int64] {
        let secretChatId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(chatId))
        return self.fixture.transaction { transaction -> [Int64] in
            var randomIds: [Int64] = []
            transaction.operationLogEnumerateEntries(peerId: secretChatId, tag: OperationLogTags.SecretIncomingEncrypted, { entry in
                if let operation = entry.contents as? SecretChatIncomingEncryptedOperation {
                    randomIds.append(operation.globallyUniqueId)
                }
                return true
            })
            return randomIds
        } ?? []
    }

    private var accountUserId: Int64 {
        return StateSyncFixture.accountPeerId.id._internalGetInt64Value()
    }

    /// One batch carrying its pts updates out of order, `[pts 102, pts 101]` with local pts 100, is applied in
    /// pts order: both messages are stored and notified in one batch, pts ends at 102 and nothing is requested.
    /// The order comes from the sort in `ptsUpdates()` alone; without it 102 meets local 100 as a hole, 101 is
    /// held behind it, and the batch costs the gap wait and a getDifference.
    func testOutOfOrderPtsUpdatesInOneBatchAreAppliedInPtsOrder() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        // Only a regression sends it (after the gap wait); answered so that it fails on the log, not a hang.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.pushAndSettle(StateSyncApi.updates([
            StateSyncApi.updateNewMessage(self.incomingMessage(102, from: 200), pts: 102),
            StateSyncApi.updateNewMessage(self.incomingMessage(101, from: 200), pts: 101)
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "the out-of-order batch was treated as a pts hole")
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 102)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 102, qts: 5, date: self.baseDate + 1, seq: 10))
        let notified = self.notifiedMessageIds()
        XCTAssertEqual(notified.count, 1, "notified: \(notified)")
        XCTAssertEqual(Set(notified.flatMap { $0 }), Set([self.messageId(user, 101), self.messageId(user, 102)]))
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// The qts twin: `[qts 7, qts 6]` with local qts 5 is applied in qts order (the sort in `qtsUpdates()`):
    /// both encrypted messages are queued for their secret chat, 6 first, qts ends at 7 and nothing is
    /// requested. With `shouldKeepOnlinePresence` false (the harness default) the applied qts is not
    /// acknowledged either: no messages.receivedQueue.
    func testOutOfOrderQtsUpdatesInOneBatchAreAppliedInQtsOrder() {
        self.launchIdle(state: self.state(pts: 100, qts: 5))
        // Only a regression sends it (after the gap wait); answered so that it fails on the log, not a hang.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 3, seq: 10)))

        self.pushAndSettle(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 7, date: self.baseDate + 2, qts: 7),
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 6, date: self.baseDate + 2, qts: 6)
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "the out-of-order batch was treated as a qts hole, or acknowledged without online presence")
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 7, date: self.baseDate + 1, seq: 10))
        XCTAssertEqual(self.queuedEncryptedRandomIds(chatId: 1), [6, 7])
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// A batch whose only content is the account's own presence (`updateUserStatus` for the account user) still
    /// queues a `processEvents` operation: the replay turns it into `delayNotificatonsUntil`, which today is
    /// read only by `AccountFinalStateEvents.isEmpty`. The operation is visible as one empty notification
    /// delivery. Whoever rewrites the events init must keep that term (or its replacement) in `isEmpty`.
    func testOwnPresenceOnlyBatchStillQueuesProcessEvents() {
        self.launchIdle()
        let deliveriesBefore = self.notifications.values.count

        self.pushAndSettle(StateSyncApi.updates([
            .updateUserStatus(.init(userId: self.accountUserId, status: .userStatusOnline(.init(expires: self.baseDate + 300))))
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.notifications.values.count, deliveriesBefore + 1, "an own-presence-only batch queued no processEvents")
        XCTAssertEqual(self.notifications.values.last?.count, 0, "the delivery carries no messages")
        XCTAssertEqual(self.isUpdating.values, [true, false])
    }

    /// Control for the test above: another user's presence alone produces empty events, so no `processEvents`
    /// is queued and nothing is delivered.
    func testAnotherUsersPresenceOnlyBatchQueuesNoProcessEvents() {
        self.seedUserChat(200)
        self.launchIdle()
        let deliveriesBefore = self.notifications.values.count

        self.pushAndSettle(StateSyncApi.updates([
            .updateUserStatus(.init(userId: 200, status: .userStatusOnline(.init(expires: self.baseDate + 300))))
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference])
        XCTAssertEqual(self.notifications.values.count, deliveriesBefore)
    }

    /// The qts acknowledgement: with `shouldKeepOnlinePresence` true, the batch's `processEvents` hands the
    /// applied qts to the ack pipeline (`appliedQtsPromise` in `AccountStateManager.Impl`), which sends exactly
    /// one `messages.receivedQueue(max_qts: 6)`. A duplicate of the same qts afterwards is skipped by the
    /// sequencer, so it acknowledges nothing again; the launch's empty difference applied no qts and
    /// acknowledged nothing.
    func testAppliedQtsIsAcknowledgedWithOneReceivedQueue() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5))
        self.makeStateManager(shouldKeepOnlinePresence: .single(true))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 1, seq: 10)))
        // `messages.receivedQueue` returns `Vector<long>`; every one is answered, so a repeat shows in the log.
        self.server.always(Name.receivedQueue, { _ in
            return .result([Int64]())
        })
        self.fixture.resetStateManager()
        self.isUpdating.wait { $0.last == false }
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames, [Name.getDifference], "precondition: the launch applied no qts")

        self.pushAndSettle(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 6, date: self.baseDate + 2, qts: 6)
        ], date: self.baseDate + 2, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.receivedQueue), "the applied qts was not acknowledged: \(self.server.requestNames)")
        // The same qts again: already applied, skipped, nothing new to acknowledge.
        self.pushAndSettle(StateSyncApi.updates([
            StateSyncApi.updateNewEncryptedMessage(chatId: 1, randomId: 6, date: self.baseDate + 2, qts: 6)
        ], date: self.baseDate + 2, seq: 0))

        XCTAssertEqual(self.server.requestNames, [Name.getDifference, Name.receivedQueue])
        XCTAssertEqual(self.server.requests.last?.payload, Api.functions.messages.receivedQueue(maxQts: 6).1.makeData(), "arguments: \(self.server.requests.last?.arguments ?? "none")")
        XCTAssertEqual(self.fixture.accountState()?.state?.qts, 6)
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

Expected: GREEN at HEAD; these pin today's behaviour. If one fails, do not change production; read the assertion:
`testOutOfOrderPtsUpdatesInOneBatchAreAppliedInPtsOrder` / `...Qts...` failing on the request log means the sort
is gone; `testOwnPresenceOnlyBatchStillQueuesProcessEvents` failing on the count means `isEmpty` no longer counts
`delayNotificatonsUntil`; `testAppliedQtsIsAcknowledgedWithOneReceivedQueue` failing on `waitForRequest` means the
applied qts no longer reaches the ack pipeline. Report such a finding instead of editing the assertion.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 479 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+5 tests (`PushOrderingPinTests`).

## Risks

- `PushOrderingPinTests.pushAndSettle` repeats the private helper of `PushCharacterizationTests`; private helpers are
  per file in this suite.
- The ack test depends on the launch's empty difference applying no qts (`updatedQts` stays nil when qts is
  unchanged); its precondition assertion names that.

## Commit message

```
TelegramCore tests: pin in-batch pts/qts order, own-presence events and the qts ack

A batch with its pts (or qts) updates out of order is applied in order with no
request; a batch holding only the account's own presence still queues a
processEvents operation (delayNotificatonsUntil is read only by isEmpty); with
online presence kept, an applied qts sends exactly one messages.receivedQueue.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
