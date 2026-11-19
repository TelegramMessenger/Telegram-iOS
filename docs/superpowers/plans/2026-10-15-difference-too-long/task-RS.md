# Task RS: the differenceTooLong reset starts from the reply's pts, and the cycle polls again

## Goal

When the main app gets `updates.differenceTooLong(pts)`, the account reset stores `pts` from the reply and keeps
the stored qts, date and seq; it no longer calls `updates.getState`. The same poll cycle then calls `getDifference`
again from the new pts instead of ending (spec section 3 points 1, 2 and 5; fixes G10; replaces Q1's "end the
cycle").

## Today (HEAD 9f61e6ca9c)

- `submodules/TelegramCore/Sources/State/ResetState.swift:6-9`: `_internal_resetAccountState(postbox:network:accountPeerId:)`
  sends `updates.getState` (`retryRequest`) and only then `fetchChatList` (`:10`).
- `ResetState.swift:156-162`: the reset's transaction overwrites pts, qts, date and seq with getState's answer. qts
  and date jump past the gap, so the gap's encrypted messages and dated updates are never fetched (audit G10).
- `ResetState.swift:120-126`: the loop over `fetchedChats.channelStates` names its value `pts`.
- `submodules/TelegramCore/Sources/State/AccountStateManager.swift:874-875`: `.differenceTooLong` becomes
  `(nil, nil, false, true)`; the reply's pts is dropped.
- `AccountStateManager.swift:948-959` (`handleResult`): runs the reset, then `finishPollCycle(events: currentEvents)`
  (the Q1 fix), so no getDifference follows the reset.
- Tests that pin the old flow and script `updates.getState`:
  `Tests/StateSync/DifferenceCharacterizationTests.swift:94-125` (flow 3), `:127-157` (slice, then tooLong),
  `:177-200` (Q11), and `Tests/StateSync/PollResultLossCharacterizationTests.swift:28-64` (Q13). After this change
  their follow-up getDifference would be unscripted (held), so all four change here.

## Design

- New signature (fixed interface): `_internal_resetAccountState(postbox:network:accountPeerId:pts:)`. The final
  write keeps the stored qts, date and seq and sets `pts`. With no inner state stored it writes no state (the next
  poll bootstraps through `updates.getState`, as today).
- The reply's pts reaches `handleResult` in the chain tuple's existing `difference` slot: `.differenceTooLong` now
  returns `(difference, nil, false, true)`, and `handleResult` unpacks `case let .differenceTooLong(data)`.
  Rejected: turning the tuple field `resetState: Bool` into `Int32?`. That type is spelled on `:842`, the poll's
  closure-parameter line, right next to area D's LIM edits (`:844-857`); with this design `:842`, `:869`, `:878`,
  `:889`, `:896`, `:924` and the `handleResult` signature stay as they are, so the two areas' anchors never meet.
- After the reset completes, `handleResult` does what the slice branch does: `removeFirst()` the running poll,
  `addOperation(.pollDifference(getNextId(), currentEvents), position: .first)`, `startFirstOperation()`.
  `addOperation`'s `queue.async` runs inline (we are on the manager queue), so the follow-up starts at once at the
  head. isUpdating stays true (only `finishPollCycle` clears it) and the carried events are delivered once, when the
  chain ends. Rejected: `finishPollCycle` then a fresh poll (two "Updating..." edges and an early event delivery).
- `ResetState.swift` loses one closure level, so the body is re-indented by 4 spaces (review with `git diff -w`).
  The `channelStates` loop variable becomes `channelPts` so it does not shadow the new `pts` parameter.
- `messages.dialogsNotModified` keeps its behaviour (complete without writing); only its comment changes, because the
  cycle now goes on. RB adds the backoff that makes the retry safe.
- Rejected: keeping `updates.getState` for seq. The follow-up getDifference returns the current seq anyway, and
  getState is exactly what skipped the gap's qts/date updates.
- Rule 5: `handleResult` is a local `let` closure with `[weak self]`; it gains no capture of a mutable local.

## Edits

1. `ResetState.swift`: the whole function from `func _internal_resetAccountState(` to the end of the file is
   replaced. New header (doc comment, parameter, no getState):
```swift
/// The account reset after `updates.differenceTooLong` (spec section 3 of the differenceTooLong design).
/// Fetches the first chat-list page, the pinned chats and the first page of each folder they reference; then,
/// in one transaction, puts a hole over every non-secret chat's history, rebuilds the chat list from the
/// answers and moves the stored pts to `pts`, the one differenceTooLong carried. qts, date and seq stay, so
/// the caller's next getDifference still fetches the gap's secret-chat messages and dated updates (G10).
/// Nothing is written until every answer is in. The caller polls again afterwards.
func _internal_resetAccountState(postbox: Postbox, network: Network, accountPeerId: PeerId, pts: Int32) -> Signal<Never, NoError> {
    return fetchChatList(accountPeerId: accountPeerId, postbox: postbox, network: network, location: .general, upperBound: .absoluteUpperBound(), hash: 0, limit: 100)
    |> mapToSignal { fetchedChats -> Signal<Never, NoError> in
        guard let fetchedChats = fetchedChats else {
            // messages.dialogsNotModified: there is nothing to reset from. Complete without writing, so the
            // poll that started the reset goes on from the old pts instead of running at the head of the
            // queue for good (Q11).
            Logger.shared.log("State", "account reset got messages.dialogsNotModified, keeping the state")
            return .complete()
        }
```
   The body (holes, chat list, peers, read states, ...) is unchanged apart from the 4-space dedent and the
   `channelPts` rename. The last block of the transaction becomes:
```swift
            if let currentState = transaction.getState() as? AuthorizedAccountState, let currentInnerState = currentState.state {
                // The pts differenceTooLong carried is the state to continue from (the constructor's own
                // definition; tdlib and Android do the same). qts, date and seq stay, so the next getDifference
                // fetches the gap's secret-chat messages and dated updates, which updates.getState skipped (G10).
                Logger.shared.log("State", "account reset: pts \(currentInnerState.pts) -> \(pts), keeping qts \(currentInnerState.qts), date \(currentInnerState.date), seq \(currentInnerState.seq)")
                transaction.setState(currentState.changedState(AuthorizedAccountState.State(pts: pts, qts: currentInnerState.qts, date: currentInnerState.date, seq: currentInnerState.seq)))
            }
```
2. `AccountStateManager.swift`, the `.differenceTooLong` case of the answer `switch` (`:874-875`):
```swift
                            switch difference {
                            case .differenceTooLong:
                                // The answer goes on to handleResult, which resets to the pts it carries.
                                return .single((difference, nil, false, true))
```
3. `AccountStateManager.swift`, the reset branch of `handleResult` (`:948-959`):
```swift
                    if resetState, let difference = difference, case let .differenceTooLong(differenceTooLongData) = difference {
                        // The reset moves pts to the one differenceTooLong carried and keeps qts, date and seq.
                        // It does not end the chain: the same cycle polls again from the new pts (G10), and the
                        // events gathered so far are delivered when that chain ends (Q1).
                        let _ = (_internal_resetAccountState(postbox: postbox, network: network, accountPeerId: accountPeerId, pts: differenceTooLongData.pts)
                        |> deliverOn(strongSelf.queue)).start(completed: {
                            guard let strongSelf = self else {
                                return
                            }
                            if case .pollDifference = strongSelf.operations.removeFirst().content {
                                strongSelf.addOperation(.pollDifference(strongSelf.getNextId(), currentEvents), position: .first)
                                strongSelf.startFirstOperation()
                            }
                        })
                    } else {
```

## Tests

Four replacements; all keep request pairs `getDialogs`/`getPinnedDialogs` as a `Set` (they go out through
`combineLatest`, order not fixed).

`DifferenceCharacterizationTests.swift`: `testDifferenceTooLongResetsAccountAndEndsTheCycle` is replaced by the
renamed flow-3 test plus the new G10 test:
```swift
    /// Flow 3 (spec section 3 points 1 and 5; G10, Q1). differenceTooLong(pts 999) resets the account without
    /// updates.getState: the first dialogs page and the pinned dialogs are fetched, the stored pts becomes 999
    /// and qts, date and seq are kept. The same cycle then polls again from pts 999 with the old date and qts,
    /// and ends when that difference is final: isUpdating clears and significantStateUpdateCompleted fires once.
    func testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .hold)
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 9, date: self.baseDate + 100, seq: 30))))
        self.server.on(Name.getDifference, .hold)
        self.fixture.resetStateManager()

        // The answer is held until the manager queue has run the poll transaction's completion, as a real round
        // trip does; PollResultLossCharacterizationTests covers an answer that beats that hop (Q13).
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        Postbox.sharedQueue.sync {}
        self.managerQueueRoundTrip()
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceTooLong(pts: 999))))

        // The reset has stored its state by the time the follow-up getDifference is sent; the cycle still runs.
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 2))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true])
        XCTAssertEqual(self.significantUpdates.values.count, 0)
        XCTAssertTrue(self.server.release(Name.getDifference, with: .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 11))))

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertEqual(names.first, Name.getDifference)
        XCTAssertEqual(Set(names.dropFirst().prefix(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertFalse(names.contains(Name.getState))
        self.assertGetDifference(3, pts: 999, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 120, seq: 11))
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }

    /// G10 (spec section 3 point 1). The getDifference after a differenceTooLong reset runs from the stored qts
    /// and date, so an encrypted message of the gap is fetched: it is queued for its secret chat (the incoming
    /// encrypted operation log; the harness seeds no SecretChatState, so nothing decrypts it or notifies) and
    /// qts advances to the difference's. Until the fix the reset took qts from updates.getState, and the
    /// message was never fetched.
    func testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage() {
        self.fixture.seedAccount(state: self.state(pts: 100, qts: 5, seq: 10))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 9, date: self.baseDate + 100, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.difference(
            newEncryptedMessages: [StateSyncApi.encryptedServiceMessage(chatId: 77, randomId: 4242, date: self.baseDate + 50)],
            state: StateSyncApi.state(pts: 999, qts: 6, date: self.baseDate + 60, seq: 10)
        )))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertFalse(names.contains(Name.getState))
        self.assertGetDifference(3, pts: 999, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 6, date: self.baseDate + 60, seq: 10))
        let secretChatId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
        let queued = self.fixture.transaction { transaction -> [Int64] in
            var randomIds: [Int64] = []
            transaction.operationLogEnumerateEntries(peerId: secretChatId, tag: OperationLogTags.SecretIncomingEncrypted, { entry in
                if let operation = entry.contents as? SecretChatIncomingEncryptedOperation {
                    randomIds.append(operation.globallyUniqueId)
                }
                return true
            })
            return randomIds
        }
        XCTAssertEqual(queued, [4242])
    }
```

`testDifferenceTooLongAfterASliceDeliversTheSliceEvents` (same name):
```swift
    /// Q1. Events carried from a differenceSlice survive a differenceTooLong in the same chain: the reset does
    /// not end the chain, the cycle polls again from the reset's pts, and the slice's events are delivered
    /// once, when that difference ends the cycle. Before stage 7 they were dropped with the cycle.
    func testDifferenceTooLongAfterASliceDeliversTheSliceEvents() {
        let user = self.seedUserChat(200)
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceSlice(
            newMessages: [self.incomingMessage(101, from: 200)],
            users: [StateSyncApi.user(id: 200, firstName: "U200")],
            intermediateState: StateSyncApi.state(pts: 150, qts: 5, date: self.baseDate + 10, seq: 10)
        )))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate + 10, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        self.waitForNotification(of: self.messageId(user, 101))
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 5, "log: \(names)")
        XCTAssertEqual(Array(names.prefix(2)), [Name.getDifference, Name.getDifference])
        XCTAssertEqual(Set(names.dropFirst(2).prefix(2)), [Name.getDialogs, Name.getPinnedDialogs])
        XCTAssertFalse(names.contains(Name.getState))
        self.assertGetDifference(1, pts: 150, date: self.baseDate + 10, qts: 5)
        self.assertGetDifference(4, pts: 999, date: self.baseDate + 10, qts: 5)
        XCTAssertNotNil(self.fixture.message(self.messageId(user, 101)))
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 120, seq: 10))
        XCTAssertEqual(self.notifiedMessageIds(), [[self.messageId(user, 101)]])
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }
```

`testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle` (same name; RB renames and extends it):
```swift
    /// Q11. When the reset's messages.getDialogs answers messages.dialogsNotModified, the reset writes nothing
    /// and completes, so the cycle goes on: it polls again from the seeded pts, and here that poll is final, so
    /// the cycle ends with pts 100. Until stage 7 the reset never completed and the poll stayed running at the
    /// head of the operation queue.
    func testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogsNotModified()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 120, seq: 10)))
        self.fixture.resetStateManager()

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()

        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertEqual(names.first, Name.getDifference)
        XCTAssertEqual(Set(names.dropFirst().prefix(2)), [Name.getDialogs, Name.getPinnedDialogs])
        // Nothing was reset: the follow-up asks from the seeded pts.
        self.assertGetDifference(3, pts: 100, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 100, qts: 5, date: self.baseDate + 120, seq: 10))
        XCTAssertEqual(self.isUpdating.values, [true, false])
        XCTAssertEqual(self.significantUpdates.values.count, 1)
    }
```

`PollResultLossCharacterizationTests.swift`, `testDifferenceAnsweredBeforeThePollContinuesIsDelivered` (same name).
The old early check `prefix(2) == [getDifference, getState]` relied on getState being sent from the very block that
receives the result; `fetchChatList` reads the account state first, so it now waits for `messages.getDialogs`:
```swift
    /// Q13. A getDifference answered before the poll's queue moves on is delivered: the reset it asks for runs
    /// (the dialogs, then the cycle's follow-up getDifference from the reset's pts), the poll is removed from the
    /// head of the queue, and `reset()` polls again.
    func testDifferenceAnsweredBeforeThePollContinuesIsDelivered() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        self.makeStateManager()
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceTooLong(pts: 999)))
        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs()))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 999, qts: 5, date: self.baseDate, seq: 10))))
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 100, seq: 10)))
        // The transaction's completion is queued on the manager's queue once its block has finished.
        self.server.answerBeforeCallerContinues(Name.getDifference, after: {
            Postbox.sharedQueue.sync {
            }
        })
        self.fixture.resetStateManager()

        XCTAssertTrue(self.server.waitForRequest(Name.getDifference))
        // The result was delivered: the reset it asks for fetches the chat list. Not from the block that receives
        // the result, as updates.getState was: fetchChatList reads the account state first.
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs))

        // The barrier sits behind the running poll and completes once the follow-up ended the cycle.
        self.drainOperationQueue()
        let names = self.server.requestNames
        XCTAssertEqual(names.count, 4, "log: \(names)")
        XCTAssertEqual(names.first, Name.getDifference)
        XCTAssertEqual(Set(names.dropFirst().prefix(2)), [Name.getDialogs, Name.getPinnedDialogs])
        self.assertGetDifference(3, pts: 999, date: self.baseDate, qts: 5)
        XCTAssertEqual(self.fixture.accountState()?.state, self.state(pts: 999, qts: 5, date: self.baseDate + 100, seq: 10))

        // Nothing is left running at the head: reset() polls again, from the state the cycle stored.
        self.server.on(Name.getDifference, .result(StateSyncApi.differenceEmpty(date: self.baseDate + 101, seq: 10)))
        self.fixture.resetStateManager()
        XCTAssertTrue(self.server.waitForRequest(Name.getDifference, count: 3))
        self.drainOperationQueue()
        XCTAssertEqual(self.server.requestNames.count, 5)
        self.assertGetDifference(4, pts: 999, date: self.baseDate + 100, qts: 5)
    }
```

### Expected RED (tests applied, production not)

The old code sends `updates.getState`, which no test scripts any more, so the scripted server holds it and the
reset never finishes:
- `testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts`: `XCTAssertTrue failed` on
  `waitForRequest(Name.getDifference, count: 2)` after 5 s; `XCTAssertEqual failed` on the mid-cycle state (pts 100
  vs 999); `release` returns false; `drainOperationQueue` fails with "signal produced nothing in 10.0 s"; then the
  request-log asserts (`names.count` 2, not 4).
- `testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`: the drain times out; `XCTAssertEqual failed:
  ("2") is not equal to ("4")`; `XCTAssertFalse failed` (getState was sent); the state and `[4242]` asserts fail.
- `testDifferenceTooLongAfterASliceDeliversTheSliceEvents`: the notification wait times out (events are held until
  the reset ends), then the drain and the request-log asserts fail.
- `testDifferenceTooLongWithDialogsNotModifiedEndsTheCycle`: drain timeout, `names.count` 2 not 4, pts asserts.
- `testDifferenceAnsweredBeforeThePollContinuesIsDelivered`: `XCTAssertTrue failed` on
  `waitForRequest(Name.getDialogs)`, then the drain and the request-log asserts.
Each RED test takes 15-30 s because of the timeouts. Every other test stays green.

Apply with the applier, from the worktree root:

```sh
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RS --check
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RS --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect the RED below
python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py . RS --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # expect all green
```

## Expected count

+1 test (the G10 test). One test is renamed (`testDifferenceTooLongResetsAccountAndEndsTheCycle` ->
`testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts`); three keep their names with new bodies.
Executed 382 → 383 in plan order (CONF before it).

## Risks

- `ResetState.swift` is a whitespace-heavy diff; check with `git diff -w` that only the header, the `channelPts`
  rename and the final state block changed.
- `PollResultLossCharacterizationTests.swift` is outside the test files this area was listed for; it had to change
  because it scripts `updates.getState`.
- `assertGetDifference` compares with `StateSyncApi.getDifferencePayload`, which hard-codes `ptsTotalLimit: nil`.
  These tests pass at RS's place in the order; area D's LIM task must update that helper (they only use the helper).
- The reset's completion is delivered with `deliverOn(strongSelf.queue)` and carries no value, so the Q13 shape
  (a completion overtaking a value) cannot drop anything here.
- A reset that dies midway leaves pts old: the next launch polls from the old pts, meets differenceTooLong again and
  redoes the reset (spec section 3, last paragraph).

## Commit message

```
TelegramCore: differenceTooLong resets from the reply's pts and keeps polling

The account reset no longer calls updates.getState. It stores the pts
updates.differenceTooLong carried and keeps qts, date and seq, so the
follow-up getDifference fetches the gap's secret-chat messages and dated
updates (G10). The poll cycle no longer ends at the reset: it polls again
from the new pts and delivers its events when that chain ends (Q1).
The reply's pts reaches handleResult in the existing difference slot.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
