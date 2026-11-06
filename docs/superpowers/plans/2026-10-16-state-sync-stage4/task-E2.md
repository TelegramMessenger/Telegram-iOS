# E2 — `ChannelResetCoordinator`: the asynchronous channel resets leave `AccountStateManager.Impl`

Spec: `docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md` §3.5. Drafted against `c8f03248d4`; runs after
E1 (it expects E1's `eventHub.notifySignificantStateUpdateCompleted()`); composed and typechecked both on
`c8f03248d4` + E1 and on Q1 (as drafted in `tasks-Q.json`, 16 Oct 11:18) + E1. Plan order: Q1 → E1 → **E2** → D → Q2 → N.

## Goal

The asynchronous channel reset — the context of pending per-channel resets of one poll cycle, the code that starts
them, and the code that replays them once the difference chain has ended and every reset has answered — moves into an
internal `ChannelResetCoordinator` (`Sources/State/ChannelResetCoordinator.swift`). Its two flags get the names the
spec gives them. Impl keeps the operation queue and the end of the cycle (events, isUpdating, the queue start), which
the coordinator reaches through one closure. C1 and Q9 stay exactly as they are, documented on the type.

## Today (`c8f03248d4`, `Sources/State/AccountStateManager.swift`; E1 changes none of these lines except the two
`significantStateUpdateCompletedPipe.putNext(Void())` of `checkChannelOperationsCompletion` and the one of
`finishPollCycle`, which read `eventHub.notifySignificantStateUpdateCompleted()` after E1)

| What | Lines |
| --- | --- |
| `ChannelOperationData` (pts, disposable, `isCompleted`; `deinit` disposes the reset) | 174-187 |
| `ChannelOperationsContext` (`pendingChannels`, `channelResults`, `events`, `canComplete`, `isInternallyComplete`) | 189-200 |
| `private var currentChannelOperationsContext: ChannelOperationsContext?` | 228 |
| `addAsyncResetChannels(peers:)`: `//TODO:pts`, the guard (head is a `.pollDifference`, else `assertionFailure`) | 640-645 |
| … the body: get/create the context, per peer the record write and the reset | 646-720 |
| `checkChannelOperationsCompletion()` | 723-789 |
| … the end of the cycle after the asynchronous replay | 767-778 |
| … the end of the cycle when nothing was reset | 781-787 |
| `finishPollCycle(events:)`'s pending-context branch | 794-799 |
| Callers of `addAsyncResetChannels`: pollDifference (on the queue; `queue.async` from `asyncResetChannels`) | 884, 926 |

Flag mapping (verified by reading every use):
- `canComplete` is written only by `finishPollCycle` (795), the end of a difference chain, and read only by
  `checkChannelOperationsCompletion` (727) → **`differenceChainEnded`**.
- `isInternallyComplete` is `!pendingChannels.contains(where: { !$0.value.isCompleted })`, true when every reset of the
  context has answered → **`allChannelsDone`**.
- `associatedDifferenceId`: already gone (deleted in stage 1, audit §10, M:173); `git grep -n associatedDifferenceId
  c8f03248d4 -- submodules/TelegramCore` finds nothing. Nothing to delete (spec deviation, below).

## Design

### Declarations (new file, internal)

```swift
final class ChannelResetCoordinator {
    private final class ChannelOperationData { … }            // moved verbatim
    private final class ChannelOperationsContext {            // moved, flags renamed and documented
        var pendingChannels: [PeerId: ChannelOperationData] = [:]
        var channelResults: [PeerId: AccountMutableState] = [:]
        var events: AccountFinalStateEvents = AccountFinalStateEvents()
        var differenceChainEnded: Bool = false                // was canComplete
        var allChannelsDone: Bool { … }                       // was isInternallyComplete
    }

    private let queue: Queue
    private let accountPeerId: PeerId
    private let postbox: Postbox
    private let network: Network
    private let currentValidityMarker: Int64
    private let replayer: FinalStateReplayer
    private let cycleEnded: (AccountFinalStateEvents?, Bool) -> Void   // (events to queue, start the queue)
    private var currentChannelOperationsContext: ChannelOperationsContext?   // moved

    init(queue: Queue, accountPeerId: PeerId, postbox: Postbox, network: Network, currentValidityMarker: Int64,
         replayer: FinalStateReplayer, cycleEnded: @escaping (AccountFinalStateEvents?, Bool) -> Void)

    func addAsyncResetChannels(peers: [(peer: Peer, pts: Int32?)])      // body: c8f03248d4:646-720, verbatim
    func endDifferenceChain(events: AccountFinalStateEvents) -> Bool     // finishPollCycle's branch, 794-798
    private func checkChannelOperationsCompletion()                      // 723-789, both cycle ends -> cycleEnded
}
```

The type's doc states what it does, that every method runs on `queue` and every signal it starts delivers there, who
owns whom, and the two known gaps:
- **C1:** the replay is unverified (`.unverifiedChannelReset`) and outside the operation queue, so a gap poll or a view
  poll of the same channel replayed before it is rolled back (pts, invalidatedPts, synchronizedUntil, read counts).
- **Q9:** the context is dropped only when the replay's result is delivered: a cycle that ends in between replays the
  same states again (duplicate events), a channel added in between is dropped with the context (its reset is
  cancelled), the delivery clears isUpdating while another poll may run; with AUTH_KEY_DUPLICATED the resets retry on
  a dead key and the context never completes (still open). `EventDeliveryOrderTests` (e28b87763f) pins the window
  that works.

### Impl after E2 (exact text; D2 is drafted against `channelResetsEnded` and `finishPollCycle` as below)

Where `currentChannelOperationsContext` was:
```swift
        /// The asynchronous channel resets of the running poll cycle (ChannelResetCoordinator.swift, state-sync spec
        /// 3.5). Built on first use, which is on the queue like every use, from the constants above and `replayer`;
        /// only this Impl holds it, and it holds this Impl only weakly (`cycleEnded`).
        private lazy var channelResetCoordinator: ChannelResetCoordinator = ChannelResetCoordinator(
            queue: self.queue,
            accountPeerId: self.accountPeerId,
            postbox: self.postbox,
            network: self.network,
            currentValidityMarker: self.currentValidityMarker,
            replayer: self.replayer,
            cycleEnded: { [weak self] events, startsFirstOperation in
                self?.channelResetsEnded(events: events, startsFirstOperation: startsFirstOperation)
            }
        )
```
`addAsyncResetChannels(peers:)` keeps its `//TODO:pts` and its guard (Q1's text, which reads the operation queue) and
then forwards:
```swift
            self.channelResetCoordinator.addAsyncResetChannels(peers: peers)
        }
```
Where `checkChannelOperationsCompletion` was:
```swift
        /// The end of a poll cycle whose difference chain ended into pending channel resets
        /// (`ChannelResetCoordinator.cycleEnded`), after the coordinator dropped its context: `events` (the cycle's,
        /// with the resets' replay merged in; nil when the replay returned nothing) are queued, isUpdating clears and
        /// significantStateUpdateCompleted fires. After an asynchronous replay nothing else starts the queue, which
        /// may be idle (Q12), so `startFirstOperation` is true; a context with nothing to replay ends inside
        /// `finishPollCycle`, whose caller starts the queue.
        private func channelResetsEnded(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {
            if let events = events, !events.isEmpty {
                self.insertProcessEvents(events)
            }
            self.currentIsUpdatingValue = false
            self.eventHub.notifySignificantStateUpdateCompleted()
            if startsFirstOperation {
                self.startFirstOperation()
            }
        }
```
`finishPollCycle` (its doc is unchanged):
```swift
        private func finishPollCycle(events: AccountFinalStateEvents) {
            if !self.channelResetCoordinator.endDifferenceChain(events: events) {
                if !events.isEmpty {
                    self.insertProcessEvents(events)
                }
                self.currentIsUpdatingValue = false
                self.eventHub.notifySignificantStateUpdateCompleted()
            }
        }
```
pollDifference's two calls of `addAsyncResetChannels(peers:)` (884, 926) are untouched.

### How the coordinator talks back, and what retains what

- **A closure given at init, through a `lazy var`.** The coordinator gets one `cycleEnded` closure that captures the
  Impl weakly. A `let` initialized in Impl's `init` cannot capture `self` before every stored property is set
  (measured: "variable 'self.coordinator' used before being initialized" in SIL), and building it there could not use
  `self.replayer` (a computed property). A weak-owner protocol was considered and rejected: the conformance would have
  to be written on Impl's declaration line, because a file-scope `extension AccountStateManager.Impl` cannot name a
  private nested type (measured: "'Impl' is inaccessible due to 'private' protection level"), and N1's script edits
  that line. The `lazy var` reuses `self.replayer` and Impl's constants unchanged, and needs no new type.
- **First use.** The coordinator is built on its first access, `finishPollCycle` or `addAsyncResetChannels`, both on
  the queue (`addAsyncResetChannels` through `queue.async` from `asyncResetChannels`, and pollDifference after its
  `deliverOn(self.queue)`). Building it has no side effect; its inputs are Impl `let`s and the replayer, which is
  built from constants ("the same value whenever and wherever it is read"). `lazy` storage is not thread-safe; every
  access is on the queue.
- **Retains.** Impl → coordinator (strong, the lazy storage) → context → `ChannelOperationData` → `MetaDisposable` →
  the running reset. The coordinator → `cycleEnded` → Impl (weak). The reset's and the replay's deliveries hold the
  coordinator weakly (`[weak self]`, as they held the Impl). No cycle: nothing holds the Impl strongly.
- **Swift 6.4 shape.** The one new capture list (`cycleEnded`) is in a closure passed as an argument and stored, not a
  local `let`, and it captures no mutable local. `[weak self]` count over AccountStateManager.swift + the new files:
  24 → 25, that closure.

### Why the behaviour is identical (every subtle point)

1. **Inline hops.** No dispatch is added, removed or converted: `deliverOn(` 14 = 14, `queue.async` 20 = 20,
   `.start(` 56 = 56, `postbox.transaction` 13 = 13 over AccountStateManager.swift + the hub + the coordinator. The
   reset's and the replay's `deliverOn(self.queue)` deliver on the same queue object (the coordinator's `queue` is
   the Impl's). `endDifferenceChain`, `addAsyncResetChannels` and `cycleEnded` are synchronous calls where inline code
   ran: in the no-results case the cycle still ends inside `finishPollCycle`, before it returns.
2. **The guard.** It stays in Impl, before the forward; a mismatch still asserts and returns without touching the
   context.
3. **`finishPollCycle`.** `if !endDifferenceChain(events:)` is the old `if let context … else`: with a context, the
   coordinator runs the old branch's three statements in order (flag, union, check) and returns true, after which
   Impl does nothing more, as before; without one it returns false and Impl runs the old `else` verbatim.
4. **The two ends of the cycle**, in the old order: the coordinator drops its context first (`currentChannelOperationsContext = nil`),
   then `channelResetsEnded` queues the events (the same `isEmpty` conditions: after the replay only when it returned a
   state, as `if let finalState { … if !mergedEvents.isEmpty … }`; with no results when `events` is non-empty), sets
   isUpdating false, fires significantStateUpdateCompleted, and starts the queue only after the asynchronous replay
   (Q12's fix, b7fde4f7b8, kept).
5. **Events reach the queue at the same moments.** `let events = channelOperationsContext.events` is still read before
   the replay transaction starts (part of Q9's window, kept), and merged with the replayed state's events on delivery.
6. **Order of resets and of the merge.** `peers` is iterated in array order and each reset is started in that loop
   (record transaction first, then the reset), verbatim; the merge is `channelResults.sorted(by: { $0.key < $1.key })`
   over the same `[PeerId: AccountMutableState]`; `pendingChannels` stays `[PeerId: ChannelOperationData]`.
7. **Error paths.** The two `assertionFailure("Invalid state")` of the reset's delivery move verbatim (counted with the
   guard's: `assertionFailure(` 10 = 10). The `.unverifiedChannelReset` replay and its record-clearing transaction move
   verbatim (R2's helper).
8. **Optional-valued writes.** `pendingChannels[peer.peer.id] = ChannelOperationData(…)` and
   `channelResults[peer.peer.id] = result` store non-optional values, verbatim.
9. **Lifetime (teardown only).** The reset's `mapToSignal` closure reads `self.accountPeerId`, `self.postbox`,
   `self.network`; it captured the Impl strongly until the reset's first Postbox transaction finished, and now
   captures the coordinator. So when the account's state manager is released while such a transaction is in flight,
   the Impl's `deinit` (and the hub's) can now run before that transaction finishes rather than right after it. The
   reset itself ends at the same point as before: when the transaction finishes, the closure starts `resetChannels`
   and is released, the last reference to the coordinator (before: to the Impl) goes, the context is released and
   `ChannelOperationData.deinit` disposes the reset. Outside teardown nothing changes.
10. **Public API.** AccountStateManager.swift's 74 `public` lines are identical and in order; the outer class is
    byte-identical; the coordinator is internal and declares nothing `public`.
11. **Postbox import.** The coordinator imports Postbox; TelegramCore is exempt from `PostboxImportCheck.py`.

## Edits

1. `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/move_E2.py . --dry-run`, then without `--dry-run`.
   It moves the two classes, the context property, the guarded body of `addAsyncResetChannels`,
   `checkChannelOperationsCompletion` and `finishPollCycle`'s pending branch; renames the two flags (declarations and
   their three uses); replaces the two cycle ends by `cycleEnded` calls (the replaced lines are listed in the script,
   `REPLACED_ASYNC_END` / `REPLACED_SYNC_END`); and writes Impl's lazy var, forward, `channelResetsEnded` and
   `finishPollCycle` head. Checks: E1 applied and E2 not; each unit once where expected; the replaced lines exactly as
   listed; moved lines (after the renames) plus generated lines = the coordinator, old file − moved − replaced +
   generated = new file; each moved block contiguous where emitted, the pieces of a unit in source order; the
   coordinator names nothing only Impl has (`operations`, `insertProcessEvents`, `currentIsUpdatingValue`,
   `eventHub`, `startFirstOperation`, …); no moved name left in AccountStateManager.swift; balanced braces. Expected:
   ```
   verified: 14 + 12 class lines, 75 addAsyncResetChannels body lines, 5 finishPollCycle branch lines, 54 checkChannelOperationsCompletion lines moved (147 non-blank); 5 flag rewrites; 8 + 5 cycle-end lines replaced by cycleEnded calls
   OK
   ```
2. `python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . E2 --check`, `--tests`, `--prod`
   (`tasks-E.json`: the new test file, and one doc line in `Sources/State/Sync/StateReplayPolicy.swift`:
   `` (`checkChannelOperationsCompletion`) `` → `` (`ChannelResetCoordinator`) `` in `ReplayPolicy.unverifiedChannelReset`'s doc).

**Assumed earlier edits.** E1, exactly as `move_E1.py` writes it (the three `….eventHub.notifySignificantStateUpdateCompleted()`).
From Q1: the guard of `addAsyncResetChannels` still ends with `            }` directly above
`            let channelOperationsContext: ChannelOperationsContext`, and Q1 leaves `checkChannelOperationsCompletion`
and `finishPollCycle` textually alone (it does in the current draft: `insertProcessEvents(_:)`, `startFirstOperation()`
and `currentIsUpdatingValue` keep their spelling). If a later Q1 round renames any of those calls, update the
script's `ASYNC_END` / `SYNC_END` constants and `IMPL_RESETS_ENDED` / `IMPL_FINISH_HEAD` to the same spelling.

## Tests

New `Tests/StateSync/ChannelResetCoordinatorTests.swift` (2 tests): the coordinator on its own at the end of a chain
that needs no request. The asynchronous paths (a reset answering, the replay, the queue start after it) stay with the
harness (`ChannelSyncCharacterizationTests`, `EventDeliveryOrderTests`). The second test covers the branch no harness
test reaches: `finalStateWithChannelRecovery` calls `asyncResetChannels` with an empty list when none of the channels
it should reset has a peer, which opens a context with nothing pending.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// `ChannelResetCoordinator` (state-sync spec 3.5) on its own, without a state manager, at the end of a difference
/// chain that needs no request. The asynchronous paths (a reset answering, the unverified replay, the queue start
/// after it) run end to end in the harness: `ChannelSyncCharacterizationTests`, `EventDeliveryOrderTests`.
final class ChannelResetCoordinatorTests: StateSyncTestCase {
    /// The coordinator's `cycleEnded` calls, recorded on its queue and read on the test thread.
    private final class EndLog {
        private let lock = NSLock()
        private var entries: [(events: AccountFinalStateEvents?, startsFirstOperation: Bool)] = []

        func append(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {
            self.lock.lock()
            self.entries.append((events, startsFirstOperation))
            self.lock.unlock()
        }

        var values: [(events: AccountFinalStateEvents?, startsFirstOperation: Bool)] {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.entries
        }
    }

    private func makeCoordinator(queue: Queue, log: EndLog) -> ChannelResetCoordinator {
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        return ChannelResetCoordinator(queue: queue, accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, currentValidityMarker: 1, replayer: replayer, cycleEnded: { events, startsFirstOperation in
            log.append(events: events, startsFirstOperation: startsFirstOperation)
        })
    }

    private func chainEvents() -> AccountFinalStateEvents {
        return AccountFinalStateEvents.testing(displayAlerts: [(text: "alert", isDropAuth: false)])
    }

    /// Without resets in the cycle the end of the chain is the caller's (`finishPollCycle` ends the cycle itself):
    /// the coordinator takes nothing and `cycleEnded` does not run.
    func testWithoutPendingResetsTheCallerEndsTheCycle() {
        let queue = Queue(name: "ChannelResetCoordinatorTests")
        let log = EndLog()
        let coordinator = self.makeCoordinator(queue: queue, log: log)
        var tookTheChain = true
        queue.sync {
            tookTheChain = coordinator.endDifferenceChain(events: self.chainEvents())
        }
        XCTAssertFalse(tookTheChain)
        XCTAssertEqual(log.values.count, 0)
    }

    /// A difference whose recovery asked for an asynchronous reset of no channel (none of them had a peer) still opens
    /// a context. The end of the chain goes there, and since no reset is pending or answered the cycle ends at once,
    /// inside `endDifferenceChain`, with the chain's events and without starting the queue (its caller does). The
    /// context is gone afterwards: the next chain's end is the caller's again.
    func testAContextWithoutResetsEndsTheCycleWhenTheChainEnds() {
        let queue = Queue(name: "ChannelResetCoordinatorTests")
        let log = EndLog()
        let coordinator = self.makeCoordinator(queue: queue, log: log)
        var endsBeforeTheChainEnded = -1
        var tookTheChain = false
        var tookTheNextChain = true
        queue.sync {
            coordinator.addAsyncResetChannels(peers: [])
            endsBeforeTheChainEnded = log.values.count
            tookTheChain = coordinator.endDifferenceChain(events: self.chainEvents())
            tookTheNextChain = coordinator.endDifferenceChain(events: AccountFinalStateEvents())
        }
        XCTAssertEqual(endsBeforeTheChainEnded, 0)
        XCTAssertTrue(tookTheChain)
        XCTAssertFalse(tookTheNextChain)
        let ends = log.values
        XCTAssertEqual(ends.count, 1)
        XCTAssertEqual(ends.first?.events?.displayAlerts.map { $0.text }, ["alert"])
        XCTAssertEqual(ends.first?.startsFirstOperation, false)
    }
}
```

Why these hold: `addAsyncResetChannels(peers: [])` creates the context and starts nothing (the loop is empty, so no
transaction and no request); `endDifferenceChain` sets `differenceChainEnded`, unions the events into the context's
empty ones (`displayAlerts` concatenate) and checks: `allChannelsDone` is true with no pending channel, `states` is
empty, so the context is dropped and `cycleEnded(events, false)` runs before `endDifferenceChain` returns true. Nothing
is left in flight, so `retainedPostboxAtCloseReason` stays nil.

## Expected count

`TelegramCoreTests`: the count after E1 + 2. Against `c8f03248d4` alone: 508 → **510** (static count of the composed
tree: 510; on top of Q1 as drafted: 522).

## Equivalence checks (for the reviewer)

Each "before" was checked on the parent tree (`c8f03248d4` + E1, scratch), each "after" on the composed scratch tree.

1. Re-run `move_E2.py --dry-run` on the parent commit and compare the printed line.
2. Nothing moved is left behind:
   `git grep -cP '(?<![A-Za-z0-9_])(canComplete|isInternallyComplete|currentChannelOperationsContext|ChannelOperationsContext|ChannelOperationData|checkChannelOperationsCompletion|pendingChannels|channelResults)(?![A-Za-z0-9_])' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → before 29, after no match.
3. The coordinator reads nothing only Impl has:
   `git grep -cP '(?<![A-Za-z0-9_])(operations|insertProcessEvents|currentIsUpdatingValue|eventHub|startFirstOperation|getNextId)(?![A-Za-z0-9_])' -- submodules/TelegramCore/Sources/State/ChannelResetCoordinator.swift`
   → no match. The same regex over the moved region of the parent (`AccountStateManager.swift` from
   `addAsyncResetChannels` to the end of `finishPollCycle`) matches 8 lines: the guard (stays), the five cycle-end
   lines the script replaces (`insertProcessEvents` ×2, `currentIsUpdatingValue` ×2, `startFirstOperation`) and the
   two of `finishPollCycle`'s `else` branch (`insertProcessEvents`, `currentIsUpdatingValue`; they stay). On the
   parent as E1 leaves it, it matches 11: the regex also hits E1's three `eventHub.notifySignificantStateUpdateCompleted()`
   lines (two cycle ends, one `else` branch), measured by the cross-area check.
4. The merge order: `git grep -cF 'channelResults.sorted(by: { $0.key < $1.key })' -- submodules/TelegramCore/Sources/State/ChannelResetCoordinator.swift` → 1.
5. The coordinator is held only by its lazy storage: `git grep -nP 'channelResetCoordinator(?!\.)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
   → only the `private lazy var channelResetCoordinator: …` line.
6. Counts over AccountStateManager.swift + AccountStateEventHub.swift + ChannelResetCoordinator.swift, comments
   stripped (before → after): `deliverOn(` 14 → 14, `queue.async` 20 → 20, `.start(` 56 → 56, `postbox.transaction`
   13 → 13, `mapToSignal` 17 → 17, `assertionFailure(` 10 → 10, `[weak self]` 24 → 25 (the `cycleEnded` closure).
7. Public lines of AccountStateManager.swift identical (74, in order); `grep -cE '^[[:space:]]*(public|open)[[:space:]]'
   submodules/TelegramCore/Sources/State/ChannelResetCoordinator.swift` → 0; the outer class from
   `    private let impl: QueueLocalObject<Impl>` to the end of the file is byte-identical to the parent's (the
   `git show` / `sed` / `cmp` steps of task-E1.md check 2).
8. Read the coordinator's `checkChannelOperationsCompletion` beside `c8f03248d4:723-789`: identical except the two
   flags and the two cycle ends; `channelResetsEnded` beside 767-778 and 781-787: the same statements in the same
   order, with `if let events = events, !events.isEmpty` standing for both old conditions.

Verified while drafting: `xcrun swiftc -parse` on every changed file and the test; module typecheck with bazel's flags
(`-warnings-as-errors`) and `-emit-sil -wmo` (definite initialization, the lazy initializer) of the composed Sources,
alone and on Q1; the composed Tests typecheck against the emitted module. A negative control (an unused `let` in the
coordinator) fails the same typecheck.

## Interface for later tasks

- **Frozen text.** D2 (`tasks-D.json`) anchors on `channelResetsEnded` (its doc and body) and on `finishPollCycle`
  exactly as `move_E2.py` writes them (`IMPL_RESETS_ENDED`, `IMPL_FINISH_HEAD`); an edit to either constant must be
  mirrored there. D1's anchor on pollDifference's two `addAsyncResetChannels(peers:)` calls is unaffected.
- **Re-entrancy for D2's reviewer.** With D2's `channelResetsEnded` calling `finishPollCycle`, the no-results path is
  re-entrant: `finishPollCycle` → `endDifferenceChain` → `checkChannelOperationsCompletion` → `cycleEnded` →
  `channelResetsEnded` → `finishPollCycle`, which finds the context already dropped and takes the `else` branch; the
  outer `finishPollCycle` then returns with nothing left to do. Equivalent, but it is the one nested call.
- **N1.** `private lazy var channelResetCoordinator: ChannelResetCoordinator = ChannelResetCoordinator(` is a
  multi-line property declaration (11 lines with its initializer); `channelResetsEnded` is `private`. The
  fetchDifference runner keeps calling Impl's `addAsyncResetChannels(peers:)`, the finish path Impl's
  `finishPollCycle`; neither needs the coordinator itself.
- **Q2.** `move_Q2.py` renames `insertProcessEvents` → `insertDispatchEvents` by code token, which includes the call
  in `channelResetsEnded`; the coordinator names no operation kind.

## Spec deviations (the code moved on since 2026-10-14)

- `associatedDifferenceId` was deleted in stage 1; there is nothing to delete.
- The spec says the coordinator "owns `checkChannelOperationsCompletion`"; it does, but the end of the cycle inside it
  (queue the events, isUpdating, significantStateUpdateCompleted, start the queue) stays in Impl
  (`channelResetsEnded`), reached through `cycleEnded`, so the coordinator never touches the operation queue and D can
  make `finishPollCycle` the single isUpdating writer.
- The spec does not name the end-of-chain call; it is `endDifferenceChain(events:) -> Bool`, the pending branch of
  `finishPollCycle`.
- Q9: since e28b87763f the window pinned by `EventDeliveryOrderTests` works; the replay-twice race and the
  AUTH_KEY_DUPLICATED half stay open and are documented on the type, as the spec asks.

## Commit message

```
TelegramCore: ChannelResetCoordinator owns the asynchronous channel resets

The pending per-channel resets of a poll cycle, the code that starts them and the unverified
replay once the difference chain has ended and every reset has answered move, verbatim, from
AccountStateManager.Impl into an internal ChannelResetCoordinator (state-sync spec 3.5). Its
flags are named for what they say: canComplete is differenceChainEnded, isInternallyComplete is
allChannelsDone. finishPollCycle hands a pending context the chain's events through
endDifferenceChain(events:); the end of the cycle (queue the events, isUpdating, the
significant-update event, the queue start after an asynchronous replay, Q12) stays in Impl,
reached through the coordinator's cycleEnded closure, which holds Impl weakly. C1 and Q9 are kept
as they are and documented on the type.

Moved by docs/superpowers/plans/2026-10-16-state-sync-stage4/move_E2.py, which checks the moved
lines as a multiset. ChannelResetCoordinatorTests pins the end of a chain without resets and of
a context with nothing to reset.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
