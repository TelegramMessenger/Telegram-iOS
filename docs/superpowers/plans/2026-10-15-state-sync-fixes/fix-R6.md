# Fix R6 (events group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `R6`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

In replayFinalState's `.UpdateStory` case (submodules/TelegramCore/Sources/State/Sync/StateReplay.swift:1767-1823), the stored item is built with the previous entry: `Stories.StoredItem(apiStoryItem: story, existingItem: previousEntryStory, ...)` at :1779. It is written to the peer's story items and the story table. The InternalStoryUpdate.added event, however, re-parses the update WITHOUT the previous entry (:1818-1819). For a min story (flags.9), existingItem supplies views, myReaction, isMy and forwardInfo (Stories.swift:2371-2397). So the event carries views nil, reaction nil, isMy false and forwardInfo nil while storage keeps the merged values. PeerStoryListContext / SearchStoryListContext replace their in-memory item wholesale from the event (StoryListContext.swift:1095+, 2301+): views, reaction, isMy and forward attribution vanish from profile and search story lists until reload.

## Design

Two edits in the same case:
1. Hoist the parse into `let storedItem = Stories.StoredItem(... existingItem: previousEntryStory ...)` followed by `if let storedItem = storedItem {`. The storage block is unchanged.
2. Replace the second parse with `if let storedItem = storedItem { .added(peerId:, item: storedItem) } else { .deleted(...) }`.

The event now carries exactly the item that was stored, `.placeholder` for storyItemSkipped included, as before. The dropped second parse had no side effects: it only did transaction.getPeer lookups for chat-participant privacy rules.

Rejected: passing `existingItem: previousEntryStory` to the second parse. It is the same value parsed twice and leaves two parses that can drift apart.

## Behaviour change

For an updateStory whose story is min and has a previous stored entry, the storyUpdates event (AccountStateManager.storyUpdates, internal) now carries the merged item: the stored views, myReaction, isMy and forwardInfo. Profile and search story lists keep those fields instead of blanking them. Nothing else changes:
- Non-min stories, stories without a previous entry, placeholders and deletions produce the same events as before.
- Storage is unchanged.
- There is one parse fewer per updateStory.

## RED (before the production change)

Measured on HEAD (hand-linked bundle, 5 of 5 runs identical). testMinStoryUpdateEventCarriesTheStoredItem fails 3 times:
- :87 ("nil") is not equal to ("Optional(5)")
- :88 ("nil") is not equal to ("Optional(TelegramCore.Stories.Item.Views(seenCount: 5, ...))")
- :89 ("Optional(false)") is not equal to ("Optional(true)")
The controls pass on HEAD: storage holds views 5 and isMy true, two .added events arrive, and the first carries views 5. This confirms the push reaches the replay, CodableEntry round-trips TelegramMediaUnsupported inside Stories.Item, and the recorder sees the pipe.
pinFlips is empty because nothing pins story events today.

## Risks

- Two consecutive pushes are used instead of seeding Stories.Item through a transaction: the first, full update stores the entry the min update then merges with. This tests the real replay path but depends on the replay storing the first item. If that storing ever breaks, the control assertions on storage fail first, so the failure is still attributed correctly.
- The dropped second parse did transaction.getPeer lookups for privacy rules only; there is no other observable effect. If a later stage makes StoredItem's init have side effects, revisit.

## New test files created by `apply_fix.py --tests`

### `submodules/TelegramCore/Tests/StateSync/StoryUpdateEventTests.swift`

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The story events a replayed `updateStory` delivers to `AccountStateManager.storyUpdates`; the profile
/// and search story lists replace their item with the event's (StoryListContext).
final class StoryUpdateEventTests: StateSyncTestCase {
    /// `storyItem#16a4b93c` with `.messageMediaUnsupported` (parsed as `TelegramMediaUnsupported`). `min`
    /// is flags.9, `views` flags.3, `out` flags.16 (read as `isMy`).
    private func storyItem(id: Int32, isMin: Bool, viewsCount: Int32?, isOut: Bool) -> Api.StoryItem {
        var flags: Int32 = 0
        if isMin {
            flags |= 1 << 9
        }
        if viewsCount != nil {
            flags |= 1 << 3
        }
        if isOut {
            flags |= 1 << 16
        }
        let views: Api.StoryViews? = viewsCount.map { count -> Api.StoryViews in
            return .storyViews(.init(flags: 0, viewsCount: count, forwardsCount: nil, reactions: nil, reactionsCount: nil, recentViewers: nil))
        }
        return .storyItem(.init(flags: flags, id: id, date: self.baseDate, fromId: nil, fwdFrom: nil, expireDate: self.baseDate + 86400, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: views, sentReaction: nil, albums: nil, music: nil))
    }

    /// A date group (no pts), as the server pushes `updateStory`.
    private func push(story: Api.StoryItem, of userId: Int64) {
        self.server.push(StateSyncApi.updates([
            .updateStory(.init(peer: StateSyncApi.peerUser(userId), story: story))
        ], date: self.baseDate + 2, seq: 0))
    }

    private func addedItems(_ batches: [[InternalStoryUpdate]], peerId: PeerId, id: Int32) -> [Stories.Item] {
        var result: [Stories.Item] = []
        for batch in batches {
            for update in batch {
                if case let .added(updatePeerId, storedItem) = update, updatePeerId == peerId, case let .item(item) = storedItem, item.id == id {
                    result.append(item)
                }
            }
        }
        return result
    }

    private func storedItem(_ id: StoryId) -> Stories.Item? {
        return self.fixture.transaction { transaction -> Stories.Item? in
            if case let .item(item)? = transaction.getStory(id: id)?.get(Stories.StoredItem.self) {
                return item
            } else {
                return nil
            }
        } ?? nil
    }

    /// Pins R6. A min story carries no views, reaction, `out` flag or forward header of its own: the replay
    /// stores it merged with the item it updates, and the event must carry that stored item, not a parse
    /// of the update alone.
    func testMinStoryUpdateEventCarriesTheStoredItem() {
        let user = self.seedUserChat(200)
        self.launchIdle()
        let storyUpdates = self.fixture.observe(self.stateManager.storyUpdates)
        self.managerQueueRoundTrip()

        // The full item: 5 views, posted by the account.
        self.push(story: self.storyItem(id: 1, isMin: false, viewsCount: 5, isOut: true), of: 200)
        self.drainOperationQueue()
        // The same story again as a min item.
        self.push(story: self.storyItem(id: 1, isMin: true, viewsCount: nil, isOut: false), of: 200)
        self.drainOperationQueue()
        storyUpdates.wait { values in
            return self.addedItems(values, peerId: user, id: 1).count >= 2
        }

        // Control: storage keeps the merged item.
        let stored = self.storedItem(StoryId(peerId: user, id: 1))
        XCTAssertEqual(stored?.views?.seenCount, 5)
        XCTAssertEqual(stored?.isMy, true)

        let added = self.addedItems(storyUpdates.values, peerId: user, id: 1)
        XCTAssertEqual(added.count, 2)
        XCTAssertEqual(added.first?.views?.seenCount, 5)
        // R6: the min update's event lost the views and isMy that storage kept.
        XCTAssertEqual(added.last?.views?.seenCount, 5)
        XCTAssertEqual(added.last?.views, stored?.views)
        XCTAssertEqual(added.last?.isMy, true)
    }
}

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`

Replace:

```swift
                if let storedItem = Stories.StoredItem(apiStoryItem: story, existingItem: previousEntryStory, peerId: peerId, transaction: transaction) {

```

with:

```swift
                let storedItem = Stories.StoredItem(apiStoryItem: story, existingItem: previousEntryStory, peerId: peerId, transaction: transaction)
                if let storedItem = storedItem {

```

### `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`

Replace:

```swift
                if let parsedItem = Stories.StoredItem(apiStoryItem: story, peerId: peerId, transaction: transaction) {
                    storyUpdates.append(InternalStoryUpdate.added(peerId: peerId, item: parsedItem))

```

with:

```swift
                // The item as stored: a min story takes its views, reaction, isMy and forward info from the
                // previous entry, which a parse without `existingItem` would drop from the event.
                if let storedItem = storedItem {
                    storyUpdates.append(InternalStoryUpdate.added(peerId: peerId, item: storedItem))

```

## Commit message

```
TelegramCore: deliver the stored story item in the updateStory event (R6)

The replay stored a min story merged with the previous entry (views, reaction,
isMy, forward info) but re-parsed the update without that entry for the
InternalStoryUpdate.added event, so profile and search story lists, which
replace their item with the event's, lost those fields until they reloaded.
The event now carries the item as stored.

StoryUpdateEventTests pushes a full story and then the same story as a min
item, and compares the second event with storage.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
