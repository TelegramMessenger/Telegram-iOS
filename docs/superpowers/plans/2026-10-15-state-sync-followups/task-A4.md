# A4: `Transaction.getHole(containing:)` answers exactly the hole that contains the id

Area A (history fill and Postbox). Plan order: area D, then A1, A2, A3, **A4**, then area B, then area C.
Follow-up "Postbox quirk" (`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`).
Apply: `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> A4 --tests`, run
PostboxTests (RED below), then `... A4 --prod`, run PostboxTests and TelegramCoreTests (GREEN). PostboxTests are
not covered by `run-make.sh`: use the `Make.py test` invocation from CLAUDE.md with
`--target //submodules/Postbox:PostboxTests`.

Revised 2026-10-16 after execution: the drafted fix (filter the table's answer) left one of this page's own
assertions failing, because the table's answer is "strictly above", not "at or above" (Today). Controller ruling:
option (a), the wrapper asks the table from `id - 1`; the table methods keep their answer. This page, its JSON and
its commit message describe the revised fix.

## Goal

`Transaction.getHole(containing:)` returns, per space, the first hole whose upper bound is strictly above the id:
for an id below a hole it returns the next hole up, and a hole that ends exactly at the id is missed. Fix it where
every caller agrees, document and pin the rest.

## Today (HEAD 2ffe3d39aa)

- `Postbox.swift:80-83`: `getHole(containing:)` returns `messageHistoryHoleIndexTable.containing(id:)` as it is.
- `MessageHistoryHoleIndexTable.swift:251-268` `containing(id:)`: for each space, `valueBox.range` from
  `key(id)` up, `limit: 1`; the key is the hole's upper bound, the value its lower bound. Two quirks:
  - the range query excludes its start key (`SqliteValueBox.swift:1155`, `WHERE key > ? AND key < ?`, and `key(id:)`
    encodes the exact id, `MessageHistoryHoleIndexTable.swift:108-120`), so the answer is the first hole whose upper
    bound is **strictly above** `id`: a hole ending exactly at `id` is never returned (found at execution: the
    drafted page assumed "at or above", and `hole(100)` below failed against a filter-only fix);
  - the lower bound is never compared with `id`, so a hole wholly above `id` is returned.

  Same shape in `MessageHistoryThreadHoleIndexTable.swift:171-189` `containing(threadId:id:)`, behind
  `Transaction.getThreadIndexHole` (`Postbox.swift:95-98`).
- **Every caller:**

| Caller | Uses | Agrees with "exactly the hole that contains the id"? |
|---|---|---|
| `StateReplay.swift:737-741` (`.groupCreated`, `.channelMigratedFromGroup`): `getHole(containing: id - 1)`, then `removeHole(1 ... id)` per space found | `Transaction.getHole` | **Yes.** Intent: remove the holes below the history's first message. The message was just stored with `.UpperHistoryBlock`, which removed `id...max` from `.everywhere` (`Postbox.swift:2280`), so the `.everywhere` hole left below it ends exactly at `id - 1`: the strictly-above answer never found it, and today the trim **never fires for `.everywhere`**. After the fix it does and removes `1...id` there, the intended behaviour (nothing of the group can exist below its first message). In a tag space the answer differs only when no hole holds `id - 1` and one starts at `id` or above: today it is "found" and trimmed by at most `id`; after the fix it is left alone, and it covers `id + 1...` either way. |
| `HistoryFillReconciliationTests.swift:101` `historyFillHoleSpaces(containing:)` (used by `HistoryFillTagReconciliationTests.swift:39`) | `Transaction.getHole` | **Yes**; its doc already says "the hole of each space that contains `id`", and the one use asks about an id inside a hole. |
| `MessageHistoryTable.swift:3082` `incomingMessageStatsInIndices` (read-state bookkeeping on deletion) | the table method | **Not verified**: "a hole above" sets `holes = true`, which invalidates the read state; changing it changes read-state sync. |
| `MessageHistoryIndexTable.swift:305` `incomingMessageCountInIds` | the table method | No caller today. |
| `StateReplay.swift:1000`, `InstallInteractiveReadMessagesAction.swift:117`, `ReplyThreadHistory.swift:354` | `getThreadIndexHole` | **No, they rely on the quirk**: "is there a hole above the thread's top message" keeps its unread count (newer messages may be unread there); a fix would zero the count. |

## Design

- **Fix the `Transaction` wrapper only**: `getHole(containing:)` asks the table from `id - 1` (`id` itself at
  `Int32.min`), so the table's exclusive start admits a hole ending exactly at `id`, then keeps only the holes whose
  range contains `id.id`. Holes of one space do not overlap, so the first hole with an upper bound at or above `id`
  is the one that contains `id`, if any does. Both of its callers agree.
- **Keep the table methods and `getThreadIndexHole` as they are, documented** ("the first hole whose upper bound is
  strictly above `id`: the range query starts after the key of `id`, and the lower bound is not checked") and
  **pinned**, since their callers either rely on it or are read-state code this task cannot verify. Doc comments are
  added to `MessageHistoryHoleIndexTable.containing(id:)`, `MessageHistoryThreadHoleIndexTable.containing(threadId:id:)`
  and `Transaction.getThreadIndexHole`.
- Rejected:
  - changing the table's `containing(id:)` itself, whether making its start inclusive (option (b)) or checking the
    lower bound: it changes read-state invalidation;
  - changing `getThreadIndexHole` the same way: its callers mean "a hole above the top message", not "containing";
  - renaming the methods (public API changes in place only, and the rename buys nothing here).

## Edits

1. `submodules/Postbox/Sources/Postbox.swift`:
   - replacement of `getHole(containing:)` (`:80-83`): doc comment, `let startId = id.id > Int32.min ? id.id - 1 : id.id`,
     `guard let holes = ...containing(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: startId)) else { return [:] }`,
     `return holes.filter { $0.value.contains(id.id) }`;
   - insertion of a doc comment before `public func getThreadIndexHole(` (`:95`), code unchanged.
2. `submodules/Postbox/Sources/MessageHistoryHoleIndexTable.swift`: doc comment before
   `func containing(id: MessageId)` (`:251`), code unchanged.
3. `submodules/Postbox/Sources/MessageHistoryThreadHoleIndexTable.swift`: doc comment before
   `func containing(threadId: Int64, id: MessageId)` (`:171`), code unchanged.

### `Postbox.swift`: `getHole(containing:)` (new text)

```swift
    /// The hole of each space that contains `id` (`range.contains(id.id)`), a hole that starts or ends exactly
    /// at `id` included; a space with no such hole is absent. The hole index's own `containing(id:)` answers,
    /// per space, the first hole whose upper bound is strictly above the id it is given (its range query
    /// excludes its start key, and it does not check the lower bound), so it is asked from `id - 1`, which
    /// admits a hole ending exactly at `id`, and its answer is filtered to the holes that contain `id`. Its
    /// other callers (read-state bookkeeping) and `getThreadIndexHole` keep the unfiltered answer.
    public func getHole(containing id: MessageId) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
        assert(!self.disposed)
        let startId = id.id > Int32.min ? id.id - 1 : id.id
        guard let holes = self.postbox?.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: startId)) else {
            return [:]
        }
        return holes.filter { $0.value.contains(id.id) }
    }
```

### Doc comments inserted

Before `Transaction.getThreadIndexHole`:

```swift
    /// The first hole of each space of the thread whose upper bound is strictly above `id`: like the hole
    /// index's `containing`, its range query excludes its start key, so a hole ending exactly at `id` is not
    /// returned, and it does not check the lower bound, so a hole wholly above `id` is returned (unlike
    /// `getHole(containing:)`). The thread read paths rely on that (StateReplay's thread read-state update,
    /// InstallInteractiveReadMessagesAction, ReplyThreadHistory): they keep a thread's unread count when its
    /// top message is read while a hole lies above it, since newer messages may be unread there. Pinned by
    /// HoleContainingTests.
```

Before `MessageHistoryHoleIndexTable.containing(id:)`:

```swift
    /// The first hole of each space whose upper bound is strictly above `id`: the range query starts after the
    /// key of `id` (`valueBox.range` excludes its start key), so a hole ending exactly at `id` is NOT returned,
    /// and the lower bound is NOT checked, so the hole returned can lie wholly above `id`.
    /// `MessageHistoryTable.incomingMessageStatsInIndices` uses this answer as it is (a hole above a removed
    /// unread message invalidates the read state), as does `MessageHistoryIndexTable.incomingMessageCountInIds`
    /// (no caller today); `Transaction.getHole(containing:)` asks it from `id - 1` and keeps only the holes that
    /// contain `id`. Pinned by HoleContainingTests.
```

Before `MessageHistoryThreadHoleIndexTable.containing(threadId:id:)`:

```swift
    /// The first hole of each space of the thread whose upper bound is strictly above `id`: the range query
    /// starts after the key of `id`, so a hole ending exactly at `id` is NOT returned, and the lower bound is
    /// NOT checked. `Transaction.getThreadIndexHole` returns it as it is, and its callers rely on that.
```

## Tests

New file `submodules/Postbox/Tests/HoleContainingTests.swift`. Trap handled: the first touch of a peer seeds a
hole over its whole history (`MessageHistoryHoleIndexTable.ensureInitialized`, the fixture's seed has message
holes for peer namespace 0), so the tests that shape holes remove `1...Int32.max-1` first; the group-created test
relies on that seed. Thread holes are not seeded (`messageThreadHoles` returns nil in the fixture).

```swift
import Foundation
import XCTest
@testable import Postbox

/// Which hole "contains" a message id. `Transaction.getHole(containing:)` answers exactly the hole whose range
/// contains the id, a hole that starts or ends at the id included. The hole indexes' own `containing` answers
/// the first hole whose upper bound is strictly above the id (the range query excludes its start key and the
/// lower bound is not checked): the read-state bookkeeping uses that answer, and so do the thread read paths
/// through `Transaction.getThreadIndexHole`, which keep a thread's unread count while a hole lies above its top
/// message.
final class HoleContainingTests: XCTestCase {
    private let peer: Int64 = 900

    /// The chat's holes are reshaped to the one hole 50...100 (the first touch of a peer seeds a hole over its
    /// whole history). Ids 10 and 101 lie outside it.
    func testGetHoleContainingAnswersOnlyAHoleThatHoldsTheId() {
        let fixture = PostboxFixture(name: "HoleContainingTests")
        defer {
            fixture.close()
        }
        let peerId = MessageHistoryTableFixture.peerId(self.peer)
        let namespace = PostboxFixture.messageNamespace
        fixture.transaction { transaction -> Void in
            transaction.removeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 50 ... 100)
        }
        func hole(_ id: Int32) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
            let messageId = MessageId(peerId: peerId, namespace: namespace, id: id)
            return fixture.transaction { transaction -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] in
                return transaction.getHole(containing: messageId)
            } ?? [:]
        }

        XCTAssertEqual(hole(10), [:], "10 lies below the hole 50...100")
        XCTAssertEqual(hole(50), [.everywhere: 50 ... 100])
        XCTAssertEqual(hole(75), [.everywhere: 50 ... 100])
        XCTAssertEqual(hole(100), [.everywhere: 50 ... 100])
        XCTAssertEqual(hole(101), [:])
    }

    /// Two holes, 20...40 and 50...100. The hole that ends exactly at 40 is the one that contains 40, not the
    /// next hole up (the index alone, asked from 40, skips it: its upper bound is not strictly above 40); the
    /// hole that starts exactly at 50 contains 50; nothing contains 45.
    func testGetHoleContainingFindsAHoleThatEndsOrStartsExactlyAtTheId() {
        let fixture = PostboxFixture(name: "HoleContainingTests.edges")
        defer {
            fixture.close()
        }
        let peerId = MessageHistoryTableFixture.peerId(self.peer)
        let namespace = PostboxFixture.messageNamespace
        fixture.transaction { transaction -> Void in
            transaction.removeHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 20 ... 40)
            transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 50 ... 100)
        }
        func hole(_ id: Int32) -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] {
            let messageId = MessageId(peerId: peerId, namespace: namespace, id: id)
            return fixture.transaction { transaction -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] in
                return transaction.getHole(containing: messageId)
            } ?? [:]
        }

        XCTAssertEqual(hole(40), [.everywhere: 20 ... 40], "a hole ending exactly at the id contains it")
        XCTAssertEqual(hole(50), [.everywhere: 50 ... 100], "a hole starting exactly at the id contains it")
        XCTAssertEqual(hole(20), [.everywhere: 20 ... 40])
        XCTAssertEqual(hole(45), [:], "45 lies between the holes")
    }

    /// What StateReplay does with a basic group's first message (`.groupCreated`, `.channelMigratedFromGroup`):
    /// it stores the message with `.UpperHistoryBlock`, which removes the `.everywhere` hole from the message's
    /// id up, then asks `getHole(containing: id - 1)` and removes `1 ... id` from every space answered. The hole
    /// left below the message ends exactly at `id - 1`, which the index alone (strictly above) never answered,
    /// so the trim did not fire for `.everywhere`; now the hole below the group's first message is found and
    /// removed. Nothing of the group can exist below its first message.
    func testGroupCreatedTrimFindsTheHoleEndingBelowTheFirstMessage() {
        let fixture = PostboxFixture(name: "HoleContainingTests.groupCreated")
        defer {
            fixture.close()
        }
        let peerId = MessageHistoryTableFixture.peerId(self.peer)
        let namespace = PostboxFixture.messageNamespace
        let firstId: Int32 = 10
        let message = StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: firstId), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "created", attributes: [], media: [])

        let holesBelow = fixture.transaction { transaction -> [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>] in
            let _ = transaction.addMessages([message], location: .UpperHistoryBlock)
            return transaction.getHole(containing: MessageId(peerId: peerId, namespace: namespace, id: firstId - 1))
        } ?? [:]
        XCTAssertEqual(holesBelow, [.everywhere: 1 ... (firstId - 1)], "the hole below the group's first message was not found")

        let remaining = fixture.transaction { transaction -> IndexSet in
            for (space, _) in holesBelow {
                transaction.removeHole(peerId: peerId, threadId: nil, namespace: namespace, space: MessageHistoryHoleOperationSpace(space), range: 1 ... firstId)
            }
            return transaction.getHoles(peerId: peerId, namespace: namespace)
        }
        XCTAssertEqual(remaining, IndexSet(), "a hole was left below the group's first message")
    }

    /// Pin: the hole index's `containing` and `Transaction.getThreadIndexHole` still answer the first hole whose
    /// upper bound is strictly above the id: 50...100 for id 10 (a hole wholly above the id), and nothing for
    /// id 100 (a hole ending exactly at the id is not returned).
    func testHoleIndexesStillAnswerTheFirstHoleStrictlyAboveTheId() {
        let peerId = MessageHistoryTableFixture.peerId(self.peer)
        let namespace = PostboxFixture.messageNamespace

        let tableFixture = MessageHistoryTableFixture(name: "HoleContainingTests.index")
        defer {
            tableFixture.close()
        }
        let indexAnswers = tableFixture.transaction { table, _ -> [[MessageHistoryHoleSpace: ClosedRange<MessageId.Id>]] in
            var operations: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
            table.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1), operations: &operations)
            table.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: namespace, space: .everywhere, range: 50 ... 100, operations: &operations)
            return [
                table.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: peerId, namespace: namespace, id: 10)),
                table.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: peerId, namespace: namespace, id: 100))
            ]
        }
        XCTAssertEqual(indexAnswers, [[.everywhere: 50 ... 100], [:]])

        let fixture = PostboxFixture(name: "HoleContainingTests.thread")
        defer {
            fixture.close()
        }
        fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peerId, threadId: 7, namespace: namespace, space: .everywhere, range: 50 ... 100)
        }
        let threadAnswers = fixture.transaction { transaction -> [[MessageHistoryHoleSpace: ClosedRange<MessageId.Id>]] in
            return [
                transaction.getThreadIndexHole(peerId: peerId, threadId: 7, namespace: namespace, containing: 10),
                transaction.getThreadIndexHole(peerId: peerId, threadId: 7, namespace: namespace, containing: 100)
            ]
        } ?? []
        XCTAssertEqual(threadAnswers, [[.everywhere: 50 ... 100], [:]])
    }
}
```

### Expected RED (tests applied, production not yet)

Measured at execution (2026-10-16) with HEAD's wrapper and these tests: `Executed 208 tests, with 6 failures`.

| Test | Before A4 `--prod` |
|---|---|
| `testGetHoleContainingAnswersOnlyAHoleThatHoldsTheId` | fails: `hole(10)` is `[.everywhere: 50...100]`, not `[:]` ("10 lies below the hole 50...100"); `hole(100)` is `[:]`, not `[.everywhere: 50...100]` (the hole ends exactly at 100); the other three pass |
| `testGetHoleContainingFindsAHoleThatEndsOrStartsExactlyAtTheId` | fails: `hole(40)` is the next hole up, `[.everywhere: 50...100]` ("a hole ending exactly at the id contains it"), and `hole(45)` is `[.everywhere: 50...100]`, not `[:]` |
| `testGroupCreatedTrimFindsTheHoleEndingBelowTheFirstMessage` | fails: `getHole(containing: 9)` is `[:]` ("the hole below the group's first message was not found"), and the hole `1...9` is left (9 indexes) |
| `testHoleIndexesStillAnswerTheFirstHoleStrictlyAboveTheId` | passes (pin; must stay green after the fix) |

The drafted fix (filter only, no `id - 1`) was also run: `hole(10)` passed and `hole(100)` still failed, which is how
the strictly-above answer was found.

After `--prod` all four pass. In TelegramCoreTests nothing changes: `HistoryFillTagReconciliationTests` asks about an
id inside the `.everywhere` hole (`1...max`) and expects no `.tag(.pinned)` hole, which the fix cannot create.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 453 tests and `//submodules/Postbox:PostboxTests` 208 (441 and 193 at HEAD 2ffe3d39aa).

+4 tests (`HoleContainingTests`) in `//submodules/Postbox:PostboxTests` (204 after A2). The page was drafted with two
(206); the revision added the edge test and the group-created trim test, so every later PostboxTests count in the
plan is 2 higher than drafted.

## Risks

- **StateReplay's group-created trim now fires for `.everywhere`** (`StateReplay.swift:738`, `.groupCreated` and
  `.channelMigratedFromGroup`). The group's first message is stored with `.UpperHistoryBlock`, which leaves the
  `.everywhere` hole ending exactly at `id - 1`; the strictly-above answer never found it, so the trim was a no-op
  there. It now removes `1...id`, so a basic group's (or a migrated channel's) history no longer shows a hole below
  its first message and no fill is asked for it. That is the trim's intent and safe: nothing of the group can exist
  below its first message. Pinned at the Postbox level by `testGroupCreatedTrimFindsTheHoleEndingBelowTheFirstMessage`
  (the replay's call sequence); no TelegramCore test drives the replay's service-message path.
- `StateReplay.swift:738`, tag spaces: when a group's first message arrives with a tag-space hole starting exactly
  at its id (no hole holding `id - 1`), that hole is no longer trimmed by one (see the table). It still covers
  `id + 1...` in both versions, so the fill a tag view asks for is the same.
- `Dictionary.filter` returns a dictionary (Swift 4+); `$0.value` is the `ClosedRange`.
- Anyone who wants "the next hole up" must use `getThreadIndexHole` (thread) or the table method; the doc comments
  say so, and that a hole ending exactly at the id is not among them.
- **Telegram-Mac.** The public `Transaction.getHole(containing:)` changes its meaning in place (now exactly
  containing: only a hole whose range holds the id, a hole ending exactly at the id included). Telegram-Mac shares
  Postbox, and its callers could not be checked from this repository: check them at merge for a caller that relied
  on "the next hole up".

## Commit message

```
Postbox: Transaction.getHole(containing:) answers exactly the hole that contains the id

The hole index's containing(id:) returns, per space, the first hole whose
upper bound is strictly above the id: its range query excludes the start
key, and it never checks the lower bound. For an id below a hole it
returned the next hole up, and a hole ending exactly at the id was missed.
The Transaction wrapper now asks the index from id - 1 and keeps only a hole
whose range contains the id, a hole starting or ending at it included. The
table method and getThreadIndexHole keep the strictly-above answer, which
read-state bookkeeping and the thread read paths rely on; both are
documented and pinned.

Behaviour change: StateReplay's .groupCreated / .channelMigratedFromGroup
trim asks getHole(containing: id - 1) right after storing the group's first
message with .UpperHistoryBlock, which leaves the .everywhere hole ending
exactly at id - 1. The trim never found that hole and now removes it, as
intended: nothing of the group can exist below its first message.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
