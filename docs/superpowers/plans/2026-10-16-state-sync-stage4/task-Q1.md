# Task Q1: `StateOperationQueue`: the operations array and its placement rules leave `AccountStateManager.Impl`

## Goal

Spec section 3.1, first half. A plain internal value type, `StateOperationQueue` (new
`Sources/State/Sync/StateOperationQueue.swift`), owns the operation array and every rule that decides where an
operation goes and when the head is done. Those rules are today loops and index arithmetic spread over `Impl`:

- `addOperation(_:position:)` first/last;
- `replaceOperations(with:)`, the replace-with-poll;
- `insertProcessEvents`, the event delivery inserted before or after other entries;
- the merge of pushed update groups into a trailing collect (`addUpdateGroups`);
- the barrier: `postponePollCompletionOperation`, the step aside at the head, subscribers joining and leaving
  (`addPollCompletion` / `removePollCompletion`) and the incoming message ids a finished event delivery adds;
- `removeFinishedPoll`'s pop;
- the pop-head-then-check completion rule, with its assert-only mismatch handling;
- the `isRunning` flag.

`Impl` keeps starting operations, its queue hop and its id counter. The queue only decides placement and tells
`Impl` when the head needs starting. The operation kinds keep their current names (`pollDifference`,
`collectUpdateGroups`, ...). Q2 renames them. No behaviour change. Twelve unit tests pin each rule's current results.

## Today (c8f03248d4, `submodules/TelegramCore/Sources/State/AccountStateManager.swift`)

- `:7-15` `private enum AccountStateManagerOperationContent` (7 cases), `:17-24` `private final class
  AccountStateManagerOperation { var isRunning; let content }`, `:26-29` `private enum
  AccountStateManagerAddOperationPosition { first, last }`.
- `:216-225` `operations_: [AccountStateManagerOperation]` behind the `operations` accessor that asserts
  `queue.isCurrent()` on get and set.
- `:501-517` `addUpdateGroups`: inside `queue.async`, a trailing `collectUpdateGroups` is replaced by a new
  operation object with the concatenated groups, its timeout and its `isRunning`, then `startFirstOperation()`;
  otherwise `addOperation(.collectUpdateGroups(groups, 0.0), position: .last)` (two textual copies).
- `:563-617` `replaceOperations(with:)`: running entries kept in order; then the non-running `processUpdateGroups`,
  the new content, one merged `pollCompletion` (new id from `getNextId()`, only if it carries a message id or a
  subscriber), replays, `processEvents`, customs. Non-running polls and collects are dropped by `default: break`.
- `:619-638` `addOperation`: `queue.async { .first: at 0 and start, unless the head runs, then at 1; .last: append,
  start if the queue was empty }`.
- `:640-645` `addAsyncResetChannels`' guard reads `self.operations.first` and `operation.content` (area E's region,
  left as it is).
- `:811-818` `removeFinishedPoll`: resets `consecutiveResetCount`, pops the head, returns whether it was a poll.
- `:820-829` `startFirstOperation`'s guard: head exists, not running, then `operation.isRunning = true`.
- The completions, each `removeFirst()` then a check:
  - `:1007` the differenceTooLong reset (no assert);
  - `:1056-1067` the collect timer;
  - `:1106` + `:1126-1128` `processUpdateGroups`;
  - `:1135-1140` `custom`;
  - `:1150-1151` + `:1244-1246` `processEvents`;
  - `:1342-1356` the barrier's `help.test` completion.
  - `:1382` + `:1390-1392` the replay.

  Each check is `else { assertionFailure() }`, except the poll's.
- `:1231-1242` `processEvents`' completion appends `events.addedIncomingMessageIds` to every `pollCompletion`,
  `assert(pollCount <= 1)`.
- `:1332-1335` `pollCompletion` at the head with entries behind it: `removeFirst()`, postpone, start.
- `:1540-1559` `insertProcessEvents`, `:1561-1571` `postponePollCompletionOperation` (`addOperation(.last)` then a
  loop asserting no barrier before the last entry), `:1573-1592` `addPollCompletion`, `:1594-1609`
  `removePollCompletion`.

## Design

### Struct, not class

`StateOperationQueue` is a struct with `private(set) var entries: [Entry]`, and `Entry` is a struct
`{ var isRunning: Bool = false; let content: AccountStateManagerOperationContent }`:

- **The queue holds no reference back to `Impl`.** No queue method can start an operation or re-enter `Impl`, which
  makes "the queue only decides placement" a property of the type. Each method after which the head may need
  starting returns `Bool`, and `Impl` starts it exactly where it did.
- **It unit-tests as a plain value.**
- **Value semantics are safe here.** No `AccountStateManagerOperation` object is ever referenced outside the array.
  `startFirstOperation`'s local `operation` is used synchronously and reads only `content`. The completions bind the
  popped object to a local only to read its `content`. The merges and updates already replace the object with a new
  one that copies `isRunning`. Object identity was never observable.

`Impl` keeps the same asserting accessor, now of type `StateOperationQueue`. Every queue call goes through
`get` / mutate a copy / `set`, the same shape every `self.operations.insert(...)` / `self.operations[i] = ...` had
through the computed property. That means one array copy per call. The old index loops made one copy per
iteration.

The three declarations move to the new file and become internal: the queue's API takes the content enum, and the
test target builds it. `AccountStateManagerOperation` and `AccountStateManagerAddOperationPosition` are replaced by
`StateOperationQueue.Entry` and `StateOperationQueue.Position`.

**Flag for area N:** after this task the operation enum and its payload types live in `StateOperationQueue.swift`,
not in `AccountStateManager.swift`, and they are internal already.

**Flags for areas E and D (cross-area edits, both small):**
- E's `processEvents` arm changes at two edges only.
  - At the top, `let topOperation = strongSelf.operations.removeFirst()` +
    `if case .processEvents(operationId, _) = topOperation.content {` become
    `if strongSelf.operations.popProcessEvents(id: operationId) {`.
  - At the bottom, the barrier loop through `assert(pollCount <= 1)` becomes
    `strongSelf.operations.addIncomingMessageIdsToBarriers(events.addedIncomingMessageIds)`, and the trailing
    `} else { assertionFailure() }` goes.

  The fan-out between them is untouched. E1's move script (drafted to run after Q1) applied cleanly on this text,
  so its fan-out line counts are counted against Q1's arm.
- D's region: the differenceTooLong reset's completion line becomes `if strongSelf.operations.popPollDifference() {`.
  `removeFinishedPoll()`'s body changes, but not its name or its call sites. `startFirstOperation`'s
  `let currentValidityMarker = self.currentValidityMarker` / `switch operation.content {` lines are unchanged.

### Declarations

```swift
enum AccountStateManagerOperationContent { /* the 7 cases of :7-15, verbatim, with a doc line each */ }

struct StateOperationQueue {
    enum Position { case first, last }
    struct Entry { var isRunning: Bool = false; let content: AccountStateManagerOperationContent }
    private(set) var entries: [Entry]
    var first: Entry? { get }
    var isEmpty: Bool { get }

    mutating func startHead() -> Entry?                                   // startFirstOperation's guard
    mutating func add(_ content: AccountStateManagerOperationContent, at position: Position) -> Bool   // start?
    mutating func absorbUpdateGroups(_ groups: [UpdateGroup]) -> Bool      // merged into a trailing collect?
    mutating func replace(with content: AccountStateManagerOperationContent, nextId: () -> Int32)
    mutating func insertEvents(id: Int32, events: AccountFinalStateEvents)
    mutating func barrierStepsAside() -> Bool
    func assertBarrierIsLast()
    mutating func addBarrierSubscriber(id: Int32, _ f: @escaping ([MessageId]) -> Void) -> Bool
    mutating func removeBarrierSubscriber(id: Int32)
    mutating func addIncomingMessageIdsToBarriers(_ addedIncomingMessageIds: [MessageId])
    mutating func popPollDifference() -> Bool                               // not asserted
    mutating func popCollectUpdateGroups() -> [UpdateGroup]?
    mutating func popProcessUpdateGroups() -> [UpdateGroup]?
    mutating func popCustom(id: Int32) -> Bool
    mutating func popProcessEvents(id: Int32) -> Bool
    mutating func popPollCompletion(id: Int32) -> ([MessageId], [(Int32, ([MessageId]) -> Void)])?
    mutating func popReplayAsynchronouslyBuiltFinalState() -> Bool
}
```

The full file, exactly as `tasks-Q.json` creates it:

```swift
import Foundation
import Postbox
import SwiftSignalKit

/// An operation of `AccountStateManager`'s queue. `AccountStateManager.Impl.startFirstOperation()` runs the head;
/// `StateOperationQueue` decides where each operation goes.
enum AccountStateManagerOperationContent {
    /// A getDifference attempt of the main app's poll cycle, with the events its chain has gathered so far.
    case pollDifference(Int32, AccountFinalStateEvents)
    /// Pushed update groups waiting on a timer. With timeout 0 they become a `processUpdateGroups` at the head; with
    /// the gap-wait timeout (`AccountStateManager.gapWaitTimeout`) a getDifference replaces the queue and the groups
    /// are never read (Q5).
    case collectUpdateGroups([UpdateGroup], Double)
    /// A batch of pushed update groups, interpreted and replayed.
    case processUpdateGroups([UpdateGroup])
    /// `addCustomOperation`'s signal, run in its turn.
    case custom(Int32, Signal<Void, NoError>)
    /// The barrier behind `pollStateUpdateCompletion()`: the incoming message ids delivered while it waits, and its
    /// subscribers, called once a `help.test` round trip ends with nothing queued behind it.
    case pollCompletion(Int32, [MessageId], [(Int32, ([MessageId]) -> Void)])
    /// The events of replayed states, delivered.
    case processEvents(Int32, AccountFinalStateEvents)
    /// A final state built outside the queue (`addReplayAsynchronouslyBuiltFinalState`), replayed in its turn.
    case replayAsynchronouslyBuiltFinalState(AccountFinalState, () -> Void)
}

/// The operations `AccountStateManager.Impl` runs one at a time, in order, and the rules that place them. Only the
/// head runs (`startHead()`), and an operation that finishes pops the head (the `pop…` methods). Everything else
/// here is placement.
///
/// A value with no reference to the manager, so it cannot start anything: a method after which the head may need
/// starting returns whether the caller must start it (`AccountStateManager.Impl.startFirstOperation()`), and after
/// the others the caller starts the head where it always did. `Impl` reaches it only on its queue, through the
/// asserting `operations` accessor.
struct StateOperationQueue {
    /// Where `add(_:at:)` puts an operation.
    enum Position {
        /// At the head, or right behind it while it runs.
        case first
        /// At the end.
        case last
    }

    struct Entry {
        /// Set by `startHead()`; an entry replaced by an updated copy keeps it. Only the head ever runs.
        var isRunning: Bool = false
        let content: AccountStateManagerOperationContent
    }

    private(set) var entries: [Entry] = []

    var first: Entry? {
        return self.entries.first
    }

    var isEmpty: Bool {
        return self.entries.isEmpty
    }

    // MARK: - The head

    /// Marks the head running and returns it; nil when the queue is empty or the head already runs.
    mutating func startHead() -> Entry? {
        guard !self.entries.isEmpty, !self.entries[0].isRunning else {
            return nil
        }
        self.entries[0].isRunning = true
        return self.entries[0]
    }

    // MARK: - Placement

    /// `.first` puts the operation at the head, or right behind the head while it runs; `.last` at the end. Returns
    /// whether the caller must start the head: after `.first` at the head, or after `.last` into an empty queue.
    mutating func add(_ content: AccountStateManagerOperationContent, at position: Position) -> Bool {
        let operation = Entry(content: content)
        switch position {
        case .first:
            if self.entries.isEmpty || !self.entries[0].isRunning {
                self.entries.insert(operation, at: 0)
                return true
            } else {
                self.entries.insert(operation, at: 1)
                return false
            }
        case .last:
            let begin = self.entries.isEmpty
            self.entries.append(operation)
            return begin
        }
    }

    /// Pushed groups join a collect that is the last entry, running or not: they are appended to its groups and take
    /// its timeout, so a timeout-0 collect processes them with its own and a gap wait drops them with its own when its
    /// timer ends in a getDifference (Q5). The entry is replaced by an updated copy that keeps `isRunning`. Returns
    /// false, changing nothing, when the queue is empty or its last entry is of another kind: the caller then queues
    /// a collect of its own.
    mutating func absorbUpdateGroups(_ groups: [UpdateGroup]) -> Bool {
        guard let last = self.entries.last else {
            return false
        }
        switch last.content {
        case .pollDifference, .processUpdateGroups, .custom, .pollCompletion, .processEvents, .replayAsynchronouslyBuiltFinalState:
            return false
        case let .collectUpdateGroups(currentGroups, timeout):
            self.entries[self.entries.count - 1] = Entry(isRunning: last.isRunning, content: .collectUpdateGroups(currentGroups + groups, timeout))
            return true
        }
    }

    /// A getDifference (`content`) replaces what is queued. Running entries stay, in their order (only the head ever
    /// runs). Behind them come, each group in queue order: the queued update batches; `content`; one barrier holding
    /// every queued barrier's message ids and subscribers, under a new id from `nextId()`, called only when there is
    /// one of either; the queued replays; the queued event deliveries; the queued custom operations. Queued polls and
    /// collects are dropped, a collect's groups with it. Starts nothing.
    mutating func replace(with content: AccountStateManagerOperationContent, nextId: () -> Int32) {
        var collectedBatches: [AccountStateManagerOperationContent] = []
        var collectedMessageIds: [MessageId] = []
        var collectedSubscribers: [(Int32, ([MessageId]) -> Void)] = []
        var collectedReplays: [(AccountFinalState, () -> Void)] = []
        var collectedEvents: [(Int32, AccountFinalStateEvents)] = []
        var customOperations: [(Int32, Signal<Void, NoError>)] = []

        var replacedOperations: [Entry] = []

        for i in 0 ..< self.entries.count {
            if self.entries[i].isRunning {
                replacedOperations.append(self.entries[i])
            } else {
                switch self.entries[i].content {
                case .processUpdateGroups:
                    collectedBatches.append(self.entries[i].content)
                case let .pollCompletion(_, messageIds, subscribers):
                    collectedMessageIds.append(contentsOf: messageIds)
                    collectedSubscribers.append(contentsOf: subscribers)
                case let .replayAsynchronouslyBuiltFinalState(finalState, completion):
                    collectedReplays.append((finalState, completion))
                case let .processEvents(operationId, events):
                    collectedEvents.append((operationId, events))
                case let .custom(operationId, customSignal):
                    customOperations.append((operationId, customSignal))
                case .pollDifference, .collectUpdateGroups:
                    // Dropped, a collect's groups with it.
                    break
                }
            }
        }

        replacedOperations.append(contentsOf: collectedBatches.map { Entry(content: $0) })

        replacedOperations.append(Entry(content: content))

        if !collectedSubscribers.isEmpty || !collectedMessageIds.isEmpty {
            replacedOperations.append(Entry(content: .pollCompletion(nextId(), collectedMessageIds, collectedSubscribers)))
        }

        for (finalState, completion) in collectedReplays {
            replacedOperations.append(Entry(content: .replayAsynchronouslyBuiltFinalState(finalState, completion)))
        }

        for (operationId, events) in collectedEvents {
            replacedOperations.append(Entry(content: .processEvents(operationId, events)))
        }

        for (operationId, customSignal) in customOperations {
            replacedOperations.append(Entry(content: .custom(operationId, customSignal)))
        }

        self.entries.removeAll()
        self.entries.append(contentsOf: replacedOperations)
    }

    /// An event delivery goes in front of the first entry that is neither running nor an event delivery: behind the
    /// running head and the deliveries already queued at the front, ahead of everything else. With no such entry, at
    /// the end. Starts nothing.
    mutating func insertEvents(id: Int32, events: AccountFinalStateEvents) {
        let operation = Entry(content: .processEvents(id, events))
        var inserted = false
        for i in 0 ..< self.entries.count {
            if self.entries[i].isRunning {
                continue
            }
            if case .processEvents = self.entries[i].content {
                continue
            }
            self.entries.insert(operation, at: i)
            inserted = true
            break
        }
        if !inserted {
            self.entries.append(operation)
        }
    }

    // MARK: - The barrier (`.pollCompletion`)

    /// A barrier that starts with entries behind it does not run: it leaves the head, and the caller queues it again
    /// at the end under a new id (`postponePollCompletionOperation`). Returns false, changing nothing, when it is the
    /// only entry; then it runs.
    mutating func barrierStepsAside() -> Bool {
        if self.entries.count > 1 {
            self.entries.removeFirst()
            return true
        } else {
            return false
        }
    }

    /// What `postponePollCompletionOperation` checks once it has queued its barrier at the end: no barrier is queued
    /// before the last entry. Debug builds only; a failure changes nothing.
    func assertBarrierIsLast() {
        for i in 0 ..< self.entries.count {
            if case .pollCompletion = self.entries[i].content {
                if i != self.entries.count - 1 {
                    assertionFailure()
                }
            }
        }
    }

    /// A `pollStateUpdateCompletion()` subscriber `(id, f)` joins the first queued barrier, running or not. Returns
    /// false, changing nothing, when none is queued: the caller then queues a barrier of its own at the end.
    mutating func addBarrierSubscriber(id: Int32, _ f: @escaping ([MessageId]) -> Void) -> Bool {
        for i in 0 ..< self.entries.count {
            if case let .pollCompletion(pollId, messageIds, subscribers) = self.entries[i].content {
                var subscribers = subscribers
                subscribers.append((id, f))
                self.entries[i] = Entry(isRunning: self.entries[i].isRunning, content: .pollCompletion(pollId, messageIds, subscribers))
                return true
            }
        }
        return false
    }

    /// A cancelled subscriber leaves every queued barrier: in each, the first subscriber with its id is removed.
    mutating func removeBarrierSubscriber(id: Int32) {
        for i in 0 ..< self.entries.count {
            if case let .pollCompletion(pollId, messages, subscribers) = self.entries[i].content {
                for j in 0 ..< subscribers.count {
                    if subscribers[j].0 == id {
                        var subscribers = subscribers
                        subscribers.remove(at: j)
                        self.entries[i] = Entry(isRunning: self.entries[i].isRunning, content: .pollCompletion(pollId, messages, subscribers))
                        break
                    }
                }
            }
        }
    }

    /// A finished event delivery appends its incoming message ids to every queued barrier, which hands them to its
    /// subscribers. At most one barrier is queued then (asserted in debug builds).
    mutating func addIncomingMessageIdsToBarriers(_ addedIncomingMessageIds: [MessageId]) {
        var pollCount = 0
        for i in 0 ..< self.entries.count {
            if case let .pollCompletion(pollId, messageIds, subscribers) = self.entries[i].content {
                pollCount += 1
                var updatedMessageIds = messageIds
                updatedMessageIds.append(contentsOf: addedIncomingMessageIds)
                self.entries[i] = Entry(isRunning: self.entries[i].isRunning, content: .pollCompletion(pollId, updatedMessageIds, subscribers))
            }
        }
        assert(pollCount <= 1)
    }

    // MARK: - Completion: pop the head, then check it

    // An operation that finishes pops the head, which is the operation it started, and acts only if the popped entry
    // is that operation: of its kind and, for a custom operation or an event delivery, with its id (a barrier's id is
    // only asserted). A mismatch is a state no path produces: the pop asserts in debug builds and returns nil or
    // false, and the caller then does nothing more; the head is gone all the same and nothing is started. The poll's
    // pop does not assert: its completions never did.

    /// The poll's completions (`AccountStateManager.Impl.removeFinishedPoll()`, the differenceTooLong reset's
    /// completion): pops the head and returns whether it was a poll. Not asserted.
    mutating func popPollDifference() -> Bool {
        if case .pollDifference = self.entries.removeFirst().content {
            return true
        } else {
            return false
        }
    }

    /// A collect's timer: pops the head and returns its groups, with every group absorbed while it waited.
    mutating func popCollectUpdateGroups() -> [UpdateGroup]? {
        if case let .collectUpdateGroups(groups, _) = self.entries.removeFirst().content {
            return groups
        } else {
            assertionFailure()
            return nil
        }
    }

    mutating func popProcessUpdateGroups() -> [UpdateGroup]? {
        if case let .processUpdateGroups(groups) = self.entries.removeFirst().content {
            return groups
        } else {
            assertionFailure()
            return nil
        }
    }

    mutating func popCustom(id: Int32) -> Bool {
        if case .custom(id, _) = self.entries.removeFirst().content {
            return true
        } else {
            assertionFailure()
            return false
        }
    }

    mutating func popProcessEvents(id: Int32) -> Bool {
        if case .processEvents(id, _) = self.entries.removeFirst().content {
            return true
        } else {
            assertionFailure()
            return false
        }
    }

    /// A barrier's `help.test` round trip: pops the head and returns the message ids and subscribers it holds now,
    /// those that joined while it ran included.
    mutating func popPollCompletion(id: Int32) -> ([MessageId], [(Int32, ([MessageId]) -> Void)])? {
        if case let .pollCompletion(topPollId, messageIds, subscribers) = self.entries.removeFirst().content {
            assert(topPollId == id)
            return (messageIds, subscribers)
        } else {
            assertionFailure()
            return nil
        }
    }

    mutating func popReplayAsynchronouslyBuiltFinalState() -> Bool {
        if case .replayAsynchronouslyBuiltFinalState = self.entries.removeFirst().content {
            return true
        } else {
            assertionFailure()
            return false
        }
    }
}
```

`first` and `isEmpty` remain because two readers outside this region use them unchanged:
- E's `addAsyncResetChannels` guard;
- the barrier completion's "is anything queued behind it".

`startHead()` returns the `Entry`, not its content, so `startFirstOperation`'s `switch operation.content {` line
stays textually identical. Area D anchors on it.

### Site mapping (Impl after Q1)

| Site | Today | After | Why identical |
| --- | --- | --- | --- |
| accessor `:216-217` | `[AccountStateManagerOperation]` | `StateOperationQueue` | same two asserts, same get/set shape |
| `addUpdateGroups` | merge or `addOperation(.collectUpdateGroups(groups, 0.0), .last)`, inside `queue.async` | `if absorbUpdateGroups(groups) { startFirstOperation() } else { addOperation(.collectUpdateGroups(groups, 0.0), position: .last) }`, inside the same `queue.async` | `absorb` returns true exactly when the last entry is a collect, and replaces it as today (groups concatenated, timeout and `isRunning` kept); its switch lists the six other kinds explicitly, as today's did |
| `replaceOperations` | the 52-line body | `self.operations.replace(with: content, nextId: { self.getNextId() })` | body moved verbatim (four locals renamed: `collectedProcessUpdateGroups`→`collectedBatches`, `collectedPollCompletionSubscribers`→`collectedSubscribers`, `collectedReplayAsynchronouslyBuiltFinalState`→`collectedReplays`, `processEvents`→`collectedEvents`); `default: break` spelled `case .pollDifference, .collectUpdateGroups: break` (the same two kinds); `nextId()` called at the same point, once, under the same condition |
| `addOperation` | `queue.async { switch … }` | `queue.async { if self.operations.add(content, at: position) { self.startFirstOperation() } }` | `add` returns true exactly where today called `startFirstOperation()` (`.first` at index 0; `.last` into an empty queue) |
| `removeFinishedPoll` | counter = 0; pop; check | counter = 0; `return self.operations.popPollDifference()` | counter reset first, as before; the pop never asserts |
| `startFirstOperation` guard | `first`, `!isRunning`, `isRunning = true` | `guard let operation = self.operations.startHead()` | `startHead` returns nil for an empty queue or a running head, otherwise sets `entries[0].isRunning` and returns the entry |
| differenceTooLong reset `:1007` | `if case .pollDifference = …removeFirst().content {` | `if strongSelf.operations.popPollDifference() {` | same pop, no assert either way (D's region: a one-line edit) |
| collect timer | `removeFirst`; `if case let .collectUpdateGroups(groups, _)`; `else assertionFailure()` | `if let groups = …popCollectUpdateGroups() {` | the pop asserts and returns nil on the same mismatch; `timeout` is still the started entry's, captured at start |
| `processUpdateGroups` | `if case let .processUpdateGroups(groups) = …removeFirst().content {` … `else assertionFailure()` | `if let groups = …popProcessUpdateGroups() {` | same |
| `custom` | `removeFirst`; `if case .custom(operationId, _)`; else assert | `if …popCustom(id: operationId) {` | kind and id matched as before |
| `processEvents` | head: `removeFirst`; `if case .processEvents(operationId, _)`; tail: the barrier loop, `assert(pollCount <= 1)`, start, `else assertionFailure()` | `if …popProcessEvents(id: operationId) {`; tail: `strongSelf.operations.addIncomingMessageIdsToBarriers(events.addedIncomingMessageIds)`, start | loop moved verbatim, the assert with it (E's region: the two edges of the arm; the fan-out between is untouched) |
| barrier at the head | `if count > 1 { removeFirst(); postpone(pre…); start }` | `if self.operations.barrierStepsAside() { postpone(pre…); start }` | `barrierStepsAside` is `count > 1 → removeFirst, true` |
| barrier's `help.test` completion | `removeFirst`; `if case let .pollCompletion(topPollId, messageIds, subscribers)`; `assert(topPollId == pollId)`; else assert | `if case let (messageIds, subscribers)? = …popPollCompletion(id: pollId) {` | the pop asserts the id and returns the popped entry's ids and subscribers, those added while it ran included |
| replay completion | `if case .replayAsynchronouslyBuiltFinalState = …removeFirst().content {` … else assert; `completion()` | `if …popReplayAsynchronouslyBuiltFinalState() {` …; `completion()` | `completion()` still runs on both paths |
| `insertProcessEvents` | `if !events.isEmpty { operation with getNextId(); loop }` | `if !events.isEmpty { self.operations.insertEvents(id: self.getNextId(), events: events) }` | the id is drawn before the placement, only for non-empty events, as before; the loop moved verbatim |
| `postponePollCompletionOperation` | `addOperation(.pollCompletion(getNextId(), …), .last)`; assert loop | the same `addOperation` line; `self.operations.assertBarrierIsLast()` | the loop moved verbatim; it still runs after `addOperation`'s inline block |
| `addPollCompletion` | loop joining the first barrier | `if self.operations.addBarrierSubscriber(id: updatedId, f) { return updatedId }` | joins the first barrier, running or not, keeping `isRunning`; otherwise the unchanged `addOperation(.pollCompletion(self.getNextId(), [], [(updatedId, f)]), .last)` |
| `removePollCompletion` | nested loops | `self.operations.removeBarrierSubscriber(id: id)` | moved verbatim |

### Subtle points

- **Queue hops.** Nothing is added or removed:
  - `addOperation` keeps its `self.queue.async`, and `postponePollCompletionOperation` and `addPollCompletion` still
    call `addOperation`;
  - `addUpdateGroups`, `addReplayAsynchronouslyBuiltFinalState`, `addCustomOperation` (`runOn(queue)`) and `reset`
    keep theirs;
  - `queue.async` occurs 20 times in `AccountStateManager.swift` before and after.

  No `Queue.async` became a direct call. The queue's methods are plain synchronous code, and every caller is
  already on the queue, which the unchanged accessor asserts.
- **Ids.** `getNextId()` keeps its 13 call sites in `AccountStateManager.swift`, in the same order relative to the
  placements. The merged barrier's id is drawn inside `replace` (through `nextId`) after the new poll's id, which the
  caller evaluated as an argument. It is drawn only when there is something to merge. Both pinned by
  `testReplace…`.
- **Assertions.** Every `assertionFailure()` / `assert` moves with its rule and keeps its condition:
  - 6 mismatch asserts into the pops;
  - the postpone loop into `assertBarrierIsLast()`;
  - `assert(pollCount <= 1)` into `addIncomingMessageIdsToBarriers`;
  - `assert(topPollId == pollId)` into `popPollCompletion`.

  `assertionFailure()` occurs 7 times in `AccountStateManager.swift` before, 0 after, and 7 times in the queue file.
  The two poll pops still do not assert.
- **Exclusivity.** A queue call is one `get` + mutation of a temporary + `set` of the asserting computed property;
  no long access to `operations_` is open while it runs. The only code the queue runs while mutating is the
  non-escaping `nextId` closure, which touches `self.nextId`, another stored property.
  Subscriber closures (`f(messageIds)`) are called by `Impl` after the pop has returned, as before.
- **Lifetimes.** Entries hold the same payload references (closures, signals, final states) the objects held, and
  release them when popped or dropped, exactly when the objects were released. No disposable or `[weak self]`
  closure changes. The `nextId` closure is non-escaping and captures `self` only for the call. No closure has the
  Swift 6.4 miscompile shape: no local `let` closure with a capture list is added.
- **Iteration order.** Only arrays are involved, iterated by index as before.
- **Signals, error paths.** Untouched. The `help.test` error and completion paths still both call `completed()`.
- **Cost.** An entry stores the enum inline, so copying the array retains each payload's references rather than
  one box per operation. Queues hold a handful of entries; this is not observable.

### Postbox

The new file `import Postbox`s for `MessageId`, as `AccountStateManager.swift` (where these lines come from) does.
`submodules/TelegramCore/` is outside `PostboxImportCheck.py`'s scope (`EXEMPT_PREFIXES`), so neither allow-list
changes.

## Edits

`tasks-Q.json`, entry `Q1`:
- 20 production replacements in `AccountStateManager.swift`, generated from the c8f03248d4 lines listed above;
- the new production file `Sources/State/Sync/StateOperationQueue.swift`;
- the new test file `Tests/StateSync/StateOperationQueueTests.swift`.

No move script: the moved bodies are small, and each is a replacement a reviewer can read beside its old text.

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q1 --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test   # compile-RED: no StateOperationQueue
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . Q1 --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Tests

New `submodules/TelegramCore/Tests/StateSync/StateOperationQueueTests.swift`: plain XCTest, no Postbox instance and no
network (`import Postbox` only for `MessageId`/`PeerId`). There is one test per rule, each asserting the result the
rule's code had in `Impl` at c8f03248d4:
- start head;
- add first;
- add last;
- the trailing-collect merge;
- the replace order;
- the replace's barrier condition;
- the event-delivery insertion;
- the barrier step-aside and postpone;
- subscriber join;
- subscriber removal;
- incoming ids;
- pop-head-then-check.

The asserting mismatch branches and `assert(pollCount <= 1)` / the postpone assert trap in a debug test process, so
they cannot be run. The poll pop's non-asserting mismatch is pinned.

Drafting check: the queue file and these tests were type-checked and run against stub types with `swiftc`. A
differential driver ran c8f03248d4's array code (copied verbatim into the driver) and this task's `Impl` code over
the queue side by side: 3000 seeds × 60 random operations (pushes, adds, resets, events, subscribers, every
completion). Queue contents, `isRunning`, ids, start calls and deliveries were identical at every step, and all 12
tests passed. That run is scratch evidence, not part of the plan; the Bazel run below is the check.

```swift
import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

/// `StateOperationQueue` (Sync/StateOperationQueue.swift): the placement rules of `AccountStateManager`'s operation
/// queue, one test per rule, each asserting what the rule did when it was code in `AccountStateManager.Impl`. No
/// Postbox and no network: the entries hold inert contents. The queue end to end is the harness's
/// (PushCharacterizationTests, StateBarrierCharacterizationTests, EventDeliveryOrderTests,
/// DifferenceCharacterizationTests).
final class StateOperationQueueTests: XCTestCase {
    // MARK: - Contents

    private func poll(_ id: Int32) -> AccountStateManagerOperationContent {
        return .pollDifference(id, AccountFinalStateEvents())
    }

    private func groups(_ pts: [Int32]) -> [UpdateGroup] {
        return pts.map { UpdateGroup.updatePts(pts: $0, ptsCount: 1) }
    }

    private func collect(_ pts: [Int32], timeout: Double) -> AccountStateManagerOperationContent {
        return .collectUpdateGroups(self.groups(pts), timeout)
    }

    private func batch(_ pts: [Int32]) -> AccountStateManagerOperationContent {
        return .processUpdateGroups(self.groups(pts))
    }

    private func custom(_ id: Int32) -> AccountStateManagerOperationContent {
        return .custom(id, .complete())
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: id)
    }

    private func barrier(_ id: Int32, messageIds: [Int32] = [], subscribers: [Int32] = []) -> AccountStateManagerOperationContent {
        return .pollCompletion(id, messageIds.map { self.messageId($0) }, subscribers.map { subscriberId -> (Int32, ([MessageId]) -> Void) in
            return (subscriberId, { _ in })
        })
    }

    private func events(_ id: Int32) -> AccountStateManagerOperationContent {
        return .processEvents(id, AccountFinalStateEvents())
    }

    private func replay(pts: Int32) -> AccountStateManagerOperationContent {
        let initialState = AccountInitialState(state: AuthorizedAccountState.State(pts: pts, qts: 5, date: 1_700_000_000, seq: 10), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        let state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        return .replayAsynchronouslyBuiltFinalState(AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false), {})
    }

    /// A queue holding `contents` in order, its head started when `headRunning`.
    private func queue(_ contents: [AccountStateManagerOperationContent], headRunning: Bool) -> StateOperationQueue {
        var queue = StateOperationQueue()
        for content in contents {
            _ = queue.add(content, at: .last)
        }
        if headRunning {
            XCTAssertNotNil(queue.startHead())
        }
        return queue
    }

    private func pts(_ groups: [UpdateGroup]) -> [Int32] {
        return groups.map { group -> Int32 in
            if case let .updatePts(pts, _) = group {
                return pts
            } else {
                return -1
            }
        }
    }

    /// One string per entry: its kind with what it carries (ids, the groups' pts, a collect's timeout, a barrier's
    /// message ids and subscriber ids), and `*` while it runs.
    private func describe(_ queue: StateOperationQueue) -> [String] {
        return queue.entries.map { entry -> String in
            let text: String
            switch entry.content {
            case let .pollDifference(id, _):
                text = "poll#\(id)"
            case let .collectUpdateGroups(groups, timeout):
                text = "collect\(self.pts(groups))@\(timeout)"
            case let .processUpdateGroups(groups):
                text = "batch\(self.pts(groups))"
            case let .custom(id, _):
                text = "custom#\(id)"
            case let .pollCompletion(id, messageIds, subscribers):
                text = "barrier#\(id)\(messageIds.map { $0.id })\(subscribers.map { $0.0 })"
            case let .processEvents(id, _):
                text = "events#\(id)"
            case let .replayAsynchronouslyBuiltFinalState(finalState, _):
                text = "replay@\(finalState.state.state.pts)"
            }
            return entry.isRunning ? text + "*" : text
        }
    }

    // MARK: - The head

    /// `startFirstOperation`'s guard: only a head that does not run yet starts, and it is marked running.
    func testStartHeadStartsTheHeadOnce() {
        var queue = StateOperationQueue()
        XCTAssertNil(queue.startHead())
        _ = queue.add(self.poll(1), at: .last)
        _ = queue.add(self.custom(2), at: .last)
        guard case .pollDifference(1, _)? = queue.startHead()?.content else {
            return XCTFail("the head did not start")
        }
        XCTAssertEqual(self.describe(queue), ["poll#1*", "custom#2"])
        XCTAssertNil(queue.startHead())
        XCTAssertTrue(queue.popPollDifference())
        guard case .custom(2, _)? = queue.startHead()?.content else {
            return XCTFail("the next head did not start")
        }
        XCTAssertEqual(self.describe(queue), ["custom#2*"])
    }

    // MARK: - Placement

    /// `addOperation(.first)`: at the head, which the caller then starts, unless the head runs; then right behind it.
    func testAddFirstGoesBehindARunningHead() {
        var queue = StateOperationQueue()
        XCTAssertTrue(queue.add(self.poll(1), at: .first))
        XCTAssertEqual(self.describe(queue), ["poll#1"])
        XCTAssertTrue(queue.add(self.custom(2), at: .first))
        XCTAssertEqual(self.describe(queue), ["custom#2", "poll#1"])
        _ = queue.startHead()
        XCTAssertFalse(queue.add(self.poll(3), at: .first))
        XCTAssertEqual(self.describe(queue), ["custom#2*", "poll#3", "poll#1"])
    }

    /// `addOperation(.last)`: at the end; the caller starts the head only when the queue was empty.
    func testAddLastStartsOnlyAnEmptyQueue() {
        var queue = StateOperationQueue()
        XCTAssertTrue(queue.add(self.custom(1), at: .last))
        XCTAssertFalse(queue.add(self.custom(2), at: .last))
        XCTAssertEqual(self.describe(queue), ["custom#1", "custom#2"])
        _ = queue.startHead()
        XCTAssertFalse(queue.add(self.custom(3), at: .last))
        XCTAssertEqual(self.describe(queue), ["custom#1*", "custom#2", "custom#3"])
    }

    /// `addUpdateGroups`: groups join a collect that is the last entry, running or not, after its own groups and with
    /// its timeout, and the entry keeps `isRunning`; with anything else last, or nothing queued, nothing changes.
    func testUpdateGroupsJoinATrailingCollect() {
        var queue = StateOperationQueue()
        XCTAssertFalse(queue.absorbUpdateGroups(self.groups([1])))
        XCTAssertTrue(queue.isEmpty)

        _ = queue.add(self.poll(1), at: .last)
        _ = queue.startHead()
        XCTAssertFalse(queue.absorbUpdateGroups(self.groups([101])))
        XCTAssertEqual(self.describe(queue), ["poll#1*"])
        _ = queue.add(self.collect([101], timeout: 0.0), at: .last)
        XCTAssertTrue(queue.absorbUpdateGroups(self.groups([102, 103])))
        XCTAssertEqual(self.describe(queue), ["poll#1*", "collect[101, 102, 103]@0.0"])

        var gapWait = self.queue([self.collect([201], timeout: 2.0)], headRunning: true)
        XCTAssertTrue(gapWait.absorbUpdateGroups(self.groups([202])))
        XCTAssertEqual(self.describe(gapWait), ["collect[201, 202]@2.0*"])

        var notLast = self.queue([self.collect([301], timeout: 0.0), self.custom(2)], headRunning: false)
        XCTAssertFalse(notLast.absorbUpdateGroups(self.groups([302])))
        XCTAssertEqual(self.describe(notLast), ["collect[301]@0.0", "custom#2"])
    }

    /// `replaceOperations`: the running head stays; behind it the queued batches, the new poll, one barrier with every
    /// queued barrier's message ids and subscribers under a new id, the replays, the event deliveries and the custom
    /// operations, each in queue order; queued polls and collects are dropped.
    func testReplaceKeepsTheRunningHeadAndOrdersTheRest() {
        var queue = self.queue([
            self.poll(1),
            self.collect([101], timeout: 0.0),
            self.batch([102]),
            self.barrier(3, messageIds: [10], subscribers: [7]),
            self.replay(pts: 100),
            self.events(4),
            self.custom(5),
            self.batch([103]),
            self.poll(6),
            self.barrier(8, messageIds: [11], subscribers: [9]),
            self.events(12),
            self.replay(pts: 200),
            self.collect([104], timeout: 2.0)
        ], headRunning: true)
        var nextIdCalls = 0
        queue.replace(with: self.poll(20), nextId: {
            nextIdCalls += 1
            return 21
        })
        XCTAssertEqual(nextIdCalls, 1)
        XCTAssertEqual(self.describe(queue), [
            "poll#1*",
            "batch[102]",
            "batch[103]",
            "poll#20",
            "barrier#21[10, 11][7, 9]",
            "replay@100",
            "replay@200",
            "events#4",
            "events#12",
            "custom#5"
        ])
    }

    /// The merged barrier is queued, and `nextId()` called, only when a queued barrier holds a message id or a
    /// subscriber; one that holds neither is dropped, and a running barrier stays where it is. With nothing running,
    /// the batches come first.
    func testReplaceQueuesABarrierOnlyWithSomethingToCarry() {
        var empty = self.queue([self.custom(1), self.barrier(2), self.batch([101])], headRunning: false)
        empty.replace(with: self.poll(3), nextId: {
            XCTFail("no barrier to carry")
            return 0
        })
        XCTAssertEqual(self.describe(empty), ["batch[101]", "poll#3", "custom#1"])

        var idsOnly = self.queue([self.barrier(2, messageIds: [10])], headRunning: false)
        idsOnly.replace(with: self.poll(3), nextId: { 4 })
        XCTAssertEqual(self.describe(idsOnly), ["poll#3", "barrier#4[10][]"])

        var subscribersOnly = self.queue([self.barrier(2, subscribers: [7])], headRunning: false)
        subscribersOnly.replace(with: self.poll(3), nextId: { 4 })
        XCTAssertEqual(self.describe(subscribersOnly), ["poll#3", "barrier#4[][7]"])

        var running = self.queue([self.barrier(2, messageIds: [10], subscribers: [7]), self.custom(5)], headRunning: true)
        running.replace(with: self.poll(3), nextId: {
            XCTFail("the running barrier is not merged")
            return 0
        })
        XCTAssertEqual(self.describe(running), ["barrier#2[10][7]*", "poll#3", "custom#5"])
    }

    /// `insertProcessEvents`: in front of the first entry that is neither running nor an event delivery, so ahead of a
    /// queued poll or barrier; with none, at the end.
    func testEventsGoBehindTheRunningHeadAndQueuedEvents() {
        var queue = self.queue([self.poll(1), self.events(2), self.poll(3), self.barrier(4, subscribers: [7])], headRunning: true)
        queue.insertEvents(id: 5, events: AccountFinalStateEvents())
        XCTAssertEqual(self.describe(queue), ["poll#1*", "events#2", "events#5", "poll#3", "barrier#4[][7]"])

        var onlyEvents = self.queue([self.custom(1), self.events(2)], headRunning: true)
        onlyEvents.insertEvents(id: 5, events: AccountFinalStateEvents())
        XCTAssertEqual(self.describe(onlyEvents), ["custom#1*", "events#2", "events#5"])

        var idle = self.queue([self.custom(1)], headRunning: false)
        idle.insertEvents(id: 5, events: AccountFinalStateEvents())
        XCTAssertEqual(self.describe(idle), ["events#5", "custom#1"])

        var empty = StateOperationQueue()
        empty.insertEvents(id: 5, events: AccountFinalStateEvents())
        XCTAssertEqual(self.describe(empty), ["events#5"])
    }

    // MARK: - The barrier

    /// A barrier that starts with entries behind it leaves the head, and `postponePollCompletionOperation` queues it
    /// at the end under a new id, where it is the last entry; alone, it stays and runs.
    func testBarrierStepsAsideToTheEnd() {
        var queue = self.queue([self.barrier(1, messageIds: [10], subscribers: [7]), self.custom(2)], headRunning: true)
        XCTAssertTrue(queue.barrierStepsAside())
        XCTAssertEqual(self.describe(queue), ["custom#2"])
        XCTAssertFalse(queue.add(self.barrier(3, messageIds: [10], subscribers: [7]), at: .last))
        queue.assertBarrierIsLast()
        XCTAssertEqual(self.describe(queue), ["custom#2", "barrier#3[10][7]"])

        var alone = self.queue([self.barrier(1)], headRunning: true)
        XCTAssertFalse(alone.barrierStepsAside())
        XCTAssertEqual(self.describe(alone), ["barrier#1[][]*"])
    }

    /// `addPollCompletion`: a subscriber joins the first queued barrier, running or not, after its subscribers; with no
    /// barrier queued nothing changes, and the caller queues one.
    func testSubscriberJoinsTheFirstBarrier() {
        var queue = self.queue([self.barrier(1, subscribers: [7]), self.custom(2), self.barrier(3)], headRunning: true)
        XCTAssertTrue(queue.addBarrierSubscriber(id: 8, { _ in }))
        XCTAssertEqual(self.describe(queue), ["barrier#1[][7, 8]*", "custom#2", "barrier#3[][]"])

        var none = self.queue([self.custom(2)], headRunning: false)
        XCTAssertFalse(none.addBarrierSubscriber(id: 8, { _ in }))
        XCTAssertEqual(self.describe(none), ["custom#2"])
    }

    /// `removePollCompletion`: in every queued barrier, the first subscriber with the id leaves; the entry keeps
    /// `isRunning`.
    func testRemovedSubscriberLeavesEveryBarrier() {
        var queue = self.queue([self.barrier(1, messageIds: [10], subscribers: [7, 8, 7]), self.barrier(2, subscribers: [7])], headRunning: true)
        queue.removeBarrierSubscriber(id: 7)
        XCTAssertEqual(self.describe(queue), ["barrier#1[10][8, 7]*", "barrier#2[][]"])
    }

    /// A finished event delivery appends its incoming message ids to the queued barrier, after the ones it holds.
    func testIncomingMessageIdsJoinTheBarrier() {
        var queue = self.queue([self.events(1), self.barrier(2, messageIds: [10], subscribers: [7])], headRunning: true)
        queue.addIncomingMessageIdsToBarriers([self.messageId(11), self.messageId(12)])
        XCTAssertEqual(self.describe(queue), ["events#1*", "barrier#2[10, 11, 12][7]"])

        var none = self.queue([self.events(1)], headRunning: true)
        none.addIncomingMessageIdsToBarriers([self.messageId(11)])
        XCTAssertEqual(self.describe(none), ["events#1*"])
    }

    // MARK: - Completion

    /// Each completion pops the head and acts only when it is the operation it started. The poll's pop also pops a
    /// head of another kind, and only reports it; the other pops assert on a mismatch, which a test cannot run.
    func testCompletionPopsTheHeadThenChecksIt() {
        var queue = self.queue([
            self.poll(1),
            self.collect([101, 102], timeout: 0.0),
            self.batch([103]),
            self.custom(2),
            self.events(3),
            self.barrier(4, messageIds: [10], subscribers: [7]),
            self.replay(pts: 100),
            self.custom(5)
        ], headRunning: true)
        XCTAssertTrue(queue.popPollDifference())
        XCTAssertEqual(queue.popCollectUpdateGroups().map { self.pts($0) }, [101, 102])
        XCTAssertEqual(queue.popProcessUpdateGroups().map { self.pts($0) }, [103])
        XCTAssertTrue(queue.popCustom(id: 2))
        XCTAssertTrue(queue.popProcessEvents(id: 3))
        guard case let (messageIds, subscribers)? = queue.popPollCompletion(id: 4) else {
            return XCTFail("no barrier")
        }
        XCTAssertEqual(messageIds, [self.messageId(10)])
        XCTAssertEqual(subscribers.map { $0.0 }, [7])
        XCTAssertTrue(queue.popReplayAsynchronouslyBuiltFinalState())
        XCTAssertEqual(self.describe(queue), ["custom#5"])
        // A poll's completion finding another head: it is popped all the same.
        XCTAssertFalse(queue.popPollDifference())
        XCTAssertTrue(queue.isEmpty)
    }
}
```

The queue end to end stays pinned by the harness:
- `PushCharacterizationTests` (collects, gap wait, Q5);
- `StateBarrierCharacterizationTests` and `EventDeliveryOrderTests`. The latter pins Q4's delivery order, which
  stays as it is: the batch's events go behind the running head and the poll's `replace` puts them after the new
  poll. `testReplace…` shows the same order at unit level;
- `DifferenceCharacterizationTests` (slices, resets, `replaceOperations` after a mismatch).

## Expected count

506 → **518** (+12), 0 failures. RED after `--tests`: compile errors naming `StateOperationQueue`.

## Equivalence checks

Counts are matching lines (`git grep -nP … | wc -l`), checked on c8f03248d4 and on the drafted result:

| Check | Before | After |
| --- | --- | --- |
| `git grep -nP '\bAccountStateManagerOperation\b' -- submodules/TelegramCore` | 16 | 0 |
| `git grep -nP 'operations\.removeFirst\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 9 | 0 |
| `git grep -nP 'operations\[' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 18 | 0 |
| `git grep -nP 'assertionFailure\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 7 | 0 |
| `git grep -nP 'assertionFailure\(\)' -- submodules/TelegramCore/Sources/State/Sync/StateOperationQueue.swift` | — | 7 |
| `git grep -nP 'entries\.removeFirst\(\)' -- submodules/TelegramCore/Sources/State/Sync/StateOperationQueue.swift` | — | 8 (7 pops + `barrierStepsAside`) |
| `git grep -nP 'getNextId\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 13 | 13 |
| `git grep -nP 'queue\.async' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 20 | 20 |
| `git grep -nP 'startFirstOperation\(\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 18 | 18 |
| `git grep -nP '\.operations\.' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 31 | 20 (all queue API) |

Read line by line:
1. Each moved body (replace, insertEvents, the barrier loops, the merge) against its old lines. The only differences
   are: `self.operations` → `self.entries`; `AccountStateManagerOperation(content: x)` + `operation.isRunning = y` →
   `Entry(isRunning: y, content: x)`; the four renamed locals in `replace`; and `default:` spelled as its two kinds.
2. Every `return true` of `add` corresponds to a `startFirstOperation()` of the old `addOperation`, and vice versa.
3. Every pop pops unconditionally, then checks the same kind (and id) the old completion checked, and asserts on the
   same mismatch. The two poll pops do not assert.
4. Each completion still calls `startFirstOperation()` exactly where it did; the replay's `completion()` still runs
   outside the check.
5. No `public` line changes: the sorted multiset of TelegramCore Sources lines containing `public`/`open` is
   identical before and after (11,650 lines).

## Commit message

```
TelegramCore: StateOperationQueue owns the operation queue's placement rules

AccountStateManager.Impl kept its operations in an array of class objects
and spread the rules that place them over a dozen loops: add first or
last, replace with a poll, insert an event delivery, merge pushed groups
into a trailing collect, the poll-completion barrier, and the completion
rule (pop the head, then act only if it is the operation that finished,
asserting otherwise). A value type, StateOperationQueue
(Sync/StateOperationQueue.swift), now owns the array, the isRunning flag
and every one of those rules; Impl keeps starting operations, its queue
hops and its id counter, and starts the head where the queue says it
must. The operation kinds keep their names. No behaviour change; twelve
unit tests pin each rule's results as Impl had them.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
