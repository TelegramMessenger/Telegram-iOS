# F2: tag fills reconcile too (pinned, mentions, reactions, poll votes, shared media); live locations do not

Area C. Plan order: ... LF (B), F1, **F2**, F3, LIM, DBG (D), LOG (A). Requires F1.
Spec: section 4 ("Scope", "Rule": "In a tag fill, only stored messages carrying that tag count"), section 7 item 8.
Apply: `python3 docs/superpowers/plans/2026-10-15-difference-too-long/apply_task.py <repo root> F2 --tests`,
run the suite with `bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (RED below),
then `... F2 --prod`, run it again (GREEN). `F2 --check` fails on a tree without F1 by construction: both of its
replacements target `HistoryFillReconciliation.swift`, which F1 creates.

## Goal

A fill in a `.tag` space of a private chat or a basic group (`messages.search` with a filter for pinned and
shared media, `messages.getUnreadMentions`, `messages.getUnreadReactions`, `messages.getUnreadPollVotes`)
confirms the stored messages carrying that tag inside its filled range that the answer did not return. One the
server still has is re-stored, which recomputes its tags: a message unpinned, or a mention read, during the gap
leaves its tag view and stays in the chat. Live-location fills stay as they are.

## Today (after F1)

- `HistoryFillReconciliation.swift` (F1): `historyFillReconciles` returns false for `.tag` and `.customTag`;
  `historyFillReconciliation` reads candidates only for `.everywhere`.
- Tag requests: `Holes.swift:621-881` at HEAD (unseen mentions `:623-677`, reactions `:678-740`, poll votes
  `:741-804`, live locations `:805-813` with `implicitelyFillHole`, filtered search `:814-876`). A tag fill
  removes the hole of its own tag space only (`MessageHistoryHoleIndexTable.remove`, `.tag` case); an
  `.everywhere` removal also removes every tag's hole.
- So a pinned or mentions view, after a reset, keeps showing a message that was unpinned or read during the gap
  once its tag hole closes.

## Design

- **Scope**: `.tag(tag)` with `tag != .liveLocation`. `messages.getRecentLocations` returns recent live
  locations with no range at all (`implicitelyFillHole`), so it proves nothing about a range. `.customTag`
  (Saved Messages reaction tags) stays out (spec section 4).
- **Candidates**: the stored messages carrying the tag, from the tag's own index
  (`Transaction.getMessageIndicesWithTag(peerId:threadId: nil, namespace:tag:)`, newest first), inside
  `filledRange`, minus every answer id. Rejected: `messageIdsInRange` plus a tag check per message (a full
  render of every stored message in the range: a pinned fill's range is often the whole history).
- Everything else is F1's path: the same plan (nearest the edge, 200 per round, partial close), the same
  confirmation and apply. The tag fill still removes only its own tag's hole.
- **Confirmation source** (controller ruling 1, applied in F1's dispatch, which F2 does not edit): a tag fill
  confirms through its own `source` with its answer's parsed peers as `knownPeers`, exactly as an `.everywhere`
  fill does; `.download` tag fills, if any, confirm too. Every error is retried until it succeeds (these fills
  confirm no channel, so `CHANNEL_PRIVATE`/`CHANNEL_INVALID` cannot occur).

## Edits

`submodules/TelegramCore/Sources/State/HistoryFillReconciliation.swift` (created by F1), two replacements:

1. In `historyFillReconciles`, old:
```swift
    switch space {
    case .everywhere:
        return true
    case .tag, .customTag:
        return false
    }
```
new:
```swift
    switch space {
    case .everywhere:
        return true
    case let .tag(tag):
        // A live-location answer (messages.getRecentLocations) proves nothing about a range.
        return tag != .liveLocation
    case .customTag:
        return false
    }
```
2. In `historyFillReconciliation`, old:
```swift
    case .tag, .customTag:
        storedIds = []
```
new:
```swift
    case let .tag(tag):
        // In a tag fill only the stored messages carrying the tag count: the tag's own index, newest
        // first, which reads at most the 1000 newest of them.
        storedIds = transaction.getMessageIndicesWithTag(peerId: peer.id, threadId: nil, namespace: namespace, tag: tag).map { $0.id }
    case .customTag:
        storedIds = []
```

The file after F2, for reference:

```swift
import Foundation
import Postbox

/// How many stored messages one confirmation round of a history fill checks (spec 2026-10-15 §4,
/// docs/superpowers/specs/2026-10-15-difference-too-long-design.md).
let historyFillConfirmationLimit = 200

/// Whether a history fill reconciles the range it closes (spec §4): a fill of a private chat or a basic
/// group (Saved Messages included), in the Cloud namespace, with no thread. Channels keep their own
/// validation; Saved Messages sublists and bot forums are threads and keep their fills as they are.
func historyFillReconciles(peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace) -> Bool {
    guard case let .direct(peerId, threadId) = peerInput, threadId == nil else {
        return false
    }
    if namespace != Namespaces.Message.Cloud {
        return false
    }
    if peerId.namespace != Namespaces.Peer.CloudUser && peerId.namespace != Namespaces.Peer.CloudGroup {
        return false
    }
    if peer.isForumOrMonoForum {
        return false
    }
    switch space {
    case .everywhere:
        return true
    case let .tag(tag):
        // A live-location answer (messages.getRecentLocations) proves nothing about a range.
        return tag != .liveLocation
    case .customTag:
        return false
    }
}

/// The stored messages one confirmation round of a history fill checks, and the part of the filled
/// range the fill closes once they are confirmed.
struct HistoryFillConfirmationPlan: Equatable {
    /// At most `limit` candidates: the ones nearest the edge the fill started from.
    var batch: [MessageId]
    /// `filledRange` when every candidate is in `batch`. Otherwise `filledRange` cut just before the
    /// nearest candidate left over on each side of the edge, so no unconfirmed message is revealed; the
    /// rest stays a hole for the next fill. It always holds the edge (the start of a `.range`, the anchor
    /// of an `.aroundId`), so the view's next hole is a new, smaller one, never the one just filled.
    var closedRange: ClosedRange<MessageId.Id>
}

/// Orders `candidates` by distance from the edge the fill started from (nearer first, the lower id on a
/// tie) and plans one round of at most `limit` of them. A downward `.range` starts at
/// `filledRange.upperBound`, an upward one at `filledRange.lowerBound`, an `.aroundId` at its anchor.
/// `candidates` must lie in `filledRange`.
func historyFillConfirmationPlan(candidates: [MessageId], direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, limit: Int) -> HistoryFillConfirmationPlan {
    let edge: MessageId.Id
    switch direction {
    case let .range(start, end):
        edge = start.id <= end.id ? filledRange.lowerBound : filledRange.upperBound
    case let .aroundId(anchor):
        edge = anchor.id
    }
    let ordered = candidates.sorted(by: { lhs, rhs in
        let lhsDistance = abs(Int64(lhs.id) - Int64(edge))
        let rhsDistance = abs(Int64(rhs.id) - Int64(edge))
        if lhsDistance != rhsDistance {
            return lhsDistance < rhsDistance
        }
        return lhs.id < rhs.id
    })
    let batchCount = max(1, limit)
    var lowerBound = filledRange.lowerBound
    var upperBound = filledRange.upperBound
    for id in ordered.dropFirst(batchCount) {
        if id.id < edge {
            lowerBound = max(lowerBound, id.id + 1)
        } else {
            upperBound = min(upperBound, id.id - 1)
        }
    }
    // The nearest candidate is always in the batch, so a left-over one is never the edge itself and,
    // with every candidate inside `filledRange`, the bounds cannot cross.
    assert(lowerBound <= upperBound)
    return HistoryFillConfirmationPlan(batch: Array(ordered.prefix(batchCount)), closedRange: lowerBound ... max(lowerBound, upperBound))
}

/// The stored ids of `filledRange` nearest the edge a fill started from, by id (`messageIdsInRange`, so
/// an imported message with a new id and an old date is where its id puts it): at most `limit` from the
/// edge's side of a `.range`, at most `limit` on each side of an `.aroundId` anchor. Those are all
/// `historyFillConfirmationPlan` needs: the round's candidates and the nearest one left over on each side.
func historyFillStoredIdsNearEdge(transaction: Transaction, peerId: PeerId, namespace: MessageId.Namespace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, limit: Int) -> [MessageId] {
    switch direction {
    case let .range(start, end):
        // A downward fill starts at the top of the range, an upward one at its bottom.
        return transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: filledRange, limit: limit, fromUpperBound: start.id > end.id)
    case let .aroundId(anchor):
        var result: [MessageId] = []
        if anchor.id >= filledRange.lowerBound {
            result.append(contentsOf: transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: filledRange.lowerBound ... min(anchor.id, filledRange.upperBound), limit: limit, fromUpperBound: true))
        }
        if anchor.id < filledRange.upperBound {
            result.append(contentsOf: transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: max(anchor.id + 1, filledRange.lowerBound) ... filledRange.upperBound, limit: limit, fromUpperBound: false))
        }
        return result
    }
}

/// What a history fill confirms before it writes anything.
struct HistoryFillReconciliation {
    var plan: HistoryFillConfirmationPlan
    /// `stableVersion` of each batch candidate when it was read. `applyStoredMessageConfirmation` leaves
    /// alone a candidate written since (an edit or a deletion that arrived meanwhile): the newer write wins.
    var versions: [MessageId: UInt32]
}

/// Reads, in the fill's parsing transaction (after the answer arrived, before anything is written), the
/// stored Cloud messages of the chat inside `filledRange` that the answer does not hold, and plans their
/// confirmation. Nil when the fill is out of scope or nothing stored is left out, the normal case: the
/// fill then proceeds exactly as before, and this read is its only added cost.
func historyFillReconciliation(transaction: Transaction, peer: Peer, peerInput: FetchMessageHistoryHoleThreadInput, namespace: MessageId.Namespace, space: MessageHistoryHoleOperationSpace, direction: MessageHistoryViewRelativeHoleDirection, filledRange: ClosedRange<MessageId.Id>, storeMessages: [StoreMessage]) -> HistoryFillReconciliation? {
    if !historyFillReconciles(peer: peer, peerInput: peerInput, namespace: namespace, space: space) {
        return nil
    }
    var answerIds = Set<MessageId>()
    for message in storeMessages {
        if case let .Id(id) = message.id {
            answerIds.insert(id)
        }
    }
    let storedIds: [MessageId]
    switch space {
    case .everywhere:
        // Of the stored ids nearest the edge, at most `answerIds.count` are the answer's own, so this many
        // hold the round's candidates and the nearest candidate left over on each side.
        storedIds = historyFillStoredIdsNearEdge(transaction: transaction, peerId: peer.id, namespace: namespace, direction: direction, filledRange: filledRange, limit: historyFillConfirmationLimit + 1 + answerIds.count)
    case let .tag(tag):
        // In a tag fill only the stored messages carrying the tag count: the tag's own index, newest
        // first, which reads at most the 1000 newest of them.
        storedIds = transaction.getMessageIndicesWithTag(peerId: peer.id, threadId: nil, namespace: namespace, tag: tag).map { $0.id }
    case .customTag:
        storedIds = []
    }
    let candidates = storedIds.filter { id in
        return id.peerId == peer.id && id.namespace == namespace && filledRange.contains(id.id) && !answerIds.contains(id)
    }
    if candidates.isEmpty {
        return nil
    }
    let plan = historyFillConfirmationPlan(candidates: candidates, direction: direction, filledRange: filledRange, limit: historyFillConfirmationLimit)
    var versions: [MessageId: UInt32] = [:]
    for id in plan.batch {
        if let message = transaction.getMessage(id) {
            versions[id] = message.stableVersion
        }
    }
    return HistoryFillReconciliation(plan: plan, versions: versions)
}
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/HistoryFillTagReconciliationTests.swift`. It uses F1's helpers
(`seedHistoryFillGroup`, `storeHistoryFillMessages`, `addHistoryFillHole`, `runHistoryFill`,
`downwardFillDirection`, `historyFillHoleSpaces`, `historyFillTaggedIds`, `HistoryFillApi.groupMessage`).

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let search = "messages.search"
private let getUnreadMentions = "messages.getUnreadMentions"
private let getRecentLocations = "messages.getRecentLocations"
private let getMessages = "messages.getMessages"

/// Tag fills reconcile too (spec 2026-10-15 §4): the stored messages carrying the tag inside the filled
/// range that the tag request did not return are confirmed with messages.getMessages. Re-storing one the
/// server still has recomputes its tags, so a message unpinned or a mention read during the gap leaves
/// its tag view and stays in the chat. A live-location fill (messages.getRecentLocations) proves nothing
/// about a range and is unchanged. Helpers are in HistoryFillReconciliationTests.swift.
final class HistoryFillTagReconciliationTests: StateSyncTestCase {
    /// 7 was pinned when stored and unpinned during the gap: the pinned search returns nothing, so 7 is
    /// confirmed. The server still has it, unpinned: it is re-stored without `.pinned`, leaves the
    /// pinned view and stays in the chat, whose own hole is untouched.
    func testPinnedFillUnpinsAMessageUnpinnedDuringTheGap() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [7], text: "pinned once", tags: [.pinned])
        self.addHistoryFillHole(peerId)
        self.server.on(search, .result(StateSyncApi.messages([])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 7, peerUserId: 500, fromUserId: 500, date: self.baseDate + 7, text: "pinned once")
        ])))

        let result = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId), space: .tag(.pinned))

        XCTAssertEqual(self.server.requestNames, [search, getMessages])
        XCTAssertNotNil(self.fixture.message(self.messageId(peerId, 7)))
        XCTAssertEqual(self.fixture.message(self.messageId(peerId, 7))?.tags.contains(.pinned), false)
        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .pinned), [])
        XCTAssertEqual(result?.removedIndices, IndexSet(integersIn: 1 ... Int(Int32.max - 1)))
        let holeSpaces = self.historyFillHoleSpaces(containing: self.messageId(peerId, 7))
        XCTAssertNil(holeSpaces[.tag(.pinned)])
        XCTAssertNotNil(holeSpaces[.everywhere])
    }

    /// 9 mentioned the account in a basic group and was read on another device during the gap: the
    /// unread-mentions request returns nothing, so 9 is confirmed. The server still has it, mentioned but
    /// no longer unread: it is re-stored without `.unseenPersonalMessage` and leaves the mentions view.
    func testMentionsFillDropsAMentionReadDuringTheGap() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let groupId = self.seedHistoryFillGroup(800)
        let authorId = StateSyncFixture.userPeerId(500)
        self.fixture.seedPeers([StateSyncFixture.makeUser(id: authorId, accessHash: 1, firstName: "U500")])
        self.storeHistoryFillMessages(peerId: groupId, ids: [9], text: "@account", authorId: authorId, tags: [.unseenPersonalMessage], attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)])
        self.addHistoryFillHole(groupId)
        self.server.on(getUnreadMentions, .result(StateSyncApi.messages([])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            HistoryFillApi.groupMessage(id: 9, chatId: 800, fromUserId: 500, date: self.baseDate + 9, text: "@account", mentioned: true, mediaUnread: false)
        ])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: groupId, threadId: nil), direction: self.downwardFillDirection(groupId), space: .tag(.unseenPersonalMessage))

        XCTAssertEqual(self.server.requestNames, [getUnreadMentions, getMessages])
        XCTAssertNotNil(self.fixture.message(self.messageId(groupId, 9)))
        XCTAssertEqual(self.fixture.message(self.messageId(groupId, 9))?.tags.contains(.unseenPersonalMessage), false)
        XCTAssertEqual(self.historyFillTaggedIds(groupId, tag: .unseenPersonalMessage), [])
    }

    /// Pin: a live-location fill is unchanged. Its answer closes the whole range without saying anything
    /// about it, so stored 30 is neither confirmed nor touched.
    func testLiveLocationFillIsUnchanged() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [30], tags: [.liveLocation])
        self.addHistoryFillHole(peerId)
        self.server.on(getRecentLocations, .result(StateSyncApi.messages([])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId), space: .tag(.liveLocation))

        XCTAssertEqual(self.server.requestNames, [getRecentLocations])
        XCTAssertEqual(self.historyFillTaggedIds(peerId, tag: .liveLocation), [self.messageId(peerId, 30)])
    }
}
```

### Expected RED (tests applied, production not yet; F1 applied)

| Test | Before F2 `--prod` |
|---|---|
| `testPinnedFillUnpinsAMessageUnpinnedDuringTheGap` | fails: `requestNames` is `["messages.search"]`, not `["messages.search", "messages.getMessages"]`; `tags.contains(.pinned)` is `true`, not `false`; `historyFillTaggedIds(.pinned)` is `[7]`, not `[]` (the hole assertions pass: the tag hole closes either way) |
| `testMentionsFillDropsAMentionReadDuringTheGap` | fails: `requestNames` is `["messages.getUnreadMentions"]`; `.unseenPersonalMessage` still set; tagged ids `[9]`, not `[]` |
| `testLiveLocationFillIsUnchanged` | passes (pin) |

After `--prod` all three pass; F1's ten stay green.

## Expected count

+3 tests (`HistoryFillTagReconciliationTests`). Executed 408 → 411 in plan order.

## Risks

- **The tag index read is capped at the 1000 newest messages with the tag** (`getMessageIndicesWithTag`). In a
  chat with more than 1000 photos, an older deleted photo is not a candidate, so the shared-media hole can close
  over it. It is still removed by any `.everywhere` fill of its range (which reconciles every stored message),
  and nothing is ever deleted wrongly. Lifting the cap needs a paged Postbox read; out of scope here.
- **Server filter vs local tags**: when the server's filter and the client's tag computation disagree about a
  message that exists, it is a candidate, confirmed as existing and re-stored with the same tags. Cost: one
  `messages.getMessages` per such fill, no data change.
- A re-stored mention keeps its `NotificationInfoMessageAttribute`; only the consumed state and tags change (as
  any re-store from the server does).

## Commit message

```
TelegramCore: tag history fills confirm the tagged messages their answer leaves out

A pinned, mentions, reactions, poll-votes or shared-media fill of a private chat or
basic group now confirms the stored messages carrying its tag inside the filled range
that the answer did not return. One the server still has is re-stored, so a message
unpinned or a mention read during a gap leaves the tag view and stays in the chat.
Live-location fills, which prove nothing about a range, are unchanged.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
