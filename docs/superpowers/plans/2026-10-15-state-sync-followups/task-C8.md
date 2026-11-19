# Task C8: tell the confirmation's channel deletion apart from a plain delete

Area C (tests only, no production change). Machine-readable edits: `tasks-C.json`, id `C8`.

## Goal

Pin that a channel message the server no longer has is deleted by `applyStoredMessageConfirmation` as a received
`updateDeleteChannelMessages` deletes it, which a plain `transaction.deleteMessages` would not (followups,
differenceTooLong test gaps: "the channel deletion path is not told apart from plain deletion in tests").

## Today

- `Sources/State/StoredMessageConfirmation.swift:306-352`: missing private-chat and basic-group ids go to
  `transaction.deleteMessages` with cached media removal; missing channel ids go to
  `_internal_deleteMessages(transaction:mediaBox:ids:)` (`:340`), the replay's `.DeleteMessages` path
  (`Sources/State/Sync/StateReplay.swift:866-870`).
- `Sources/TelegramEngine/Messages/DeleteMessages.swift:42-74` `_internal_deleteMessages`: for a channel Cloud message
  with a `threadId`, `updateMessageThreadStats(removedCount: 1)` (`Sources/Utils/UpdateMessageMedia.swift:37-121`,
  supergroups only: broadcasts return early) lowers the thread root's `ReplyThreadMessageAttribute.count`; and every
  anchor's `EphemeralReplacementMessageAttribute.replacementMessageId` is deleted with it (`:25-33`, `:72-73`).
- `StoredMessageConfirmationTests.testApplyDeletesAMissingChannelMessage` checks only that the message is gone.
- Area B's B3 keeps `applyStoredMessageConfirmation`'s signature and reports deletions through the state manager
  registered for the media box; with none registered (as here) only the storage changes.

## Design

- Two tests on a supergroup (`isBroadcast: false`, so thread stats apply), applying a confirmation directly with the
  versions read just before, as `StoredMessageConfirmationTests` does:
  1. thread root 5 with `ReplyThreadMessageAttribute(count: 2)`, replies 6 and 7 in thread 5; 6 missing: deleted, root
     count 1, 7 kept;
  2. anchor 8 with an active `EphemeralReplacementMessageAttribute` pointing at
     `(group, EphemeralAnchored, 1)`, which is stored; 8 missing: both gone.
- Each failure message says the channel message was deleted as plain storage.
- Rejected: driving it through the account reset or a chat-list fill. Both store the page's chat over the stored one
  and add their own writes; the direct call isolates the arm the gap is about.
- Not pinned: the private-chat arm leaves an anchor's ephemeral replacement in place, as a received
  `updateDeleteMessages` does (`StateReplay.swift:857-865` deletes by global id only). That is the replay's own
  behaviour, outside this gap; noted for the owner.

## Edits

Apply with the plan's applier from the repository root (C tasks apply after areas D, A and B, in order C1 to C9):
```sh
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C8 --check
python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py . C8 --tests
```
There is no `--prod` step: area C changes test code only.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/ConfirmationChannelDeletionTests.swift`:

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The channel arm of `applyStoredMessageConfirmation` (StoredMessageConfirmation.swift) deletes a missing
/// channel message as a received `updateDeleteChannelMessages` does (`.DeleteMessages` in StateReplay.swift,
/// `_internal_deleteMessages` in DeleteMessages.swift), not as a plain `transaction.deleteMessages`: the thread
/// the message replied in counts one reply less, and an ephemeral replacement anchored to the message goes with
/// it. StoredMessageConfirmationTests.testApplyDeletesAMissingChannelMessage only checks that the message is
/// gone, which a plain delete also passes. Driven directly: no state manager.
final class ConfirmationChannelDeletionTests: StateSyncTestCase {
    /// A supergroup (`.group` info: thread stats are kept for groups, not broadcasts) the account is in, at pts 10.
    private func seedSupergroup(_ id: Int64) -> PeerId {
        let peerId = StateSyncFixture.channelPeerId(id)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: peerId, accessHash: 1, title: "G\(id)", isBroadcast: false), state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: peerId)
        return peerId
    }

    /// Stores message `id` (`.Random`: no hole moves) in thread `threadId` with `attributes`.
    private func store(_ id: MessageId, threadId: Int64?, attributes: [MessageAttribute] = []) {
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: self.baseDate + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "stored", attributes: attributes, media: [])
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([message], location: .Random)
        }
    }

    /// Applies a confirmation in which the server no longer has `ids`, with the versions they are stored at
    /// now, as a caller that read them just before would.
    private func applyMissing(_ ids: [MessageId], file: StaticString = #filePath, line: UInt = #line) -> [MessageId]? {
        let versions = self.fixture.transaction { transaction -> [MessageId: UInt32] in
            var result: [MessageId: UInt32] = [:]
            for id in ids {
                if let message = transaction.getMessage(id) {
                    result[id] = message.stableVersion
                }
            }
            return result
        } ?? [:]
        let mediaBox = self.fixture.postbox.mediaBox
        let confirmation = StoredMessageConfirmation(existing: [], peers: AccumulatedPeers(), missing: Set(ids))
        return self.fixture.transaction({ transaction -> [MessageId] in
            return applyStoredMessageConfirmation(transaction: transaction, accountPeerId: StateSyncFixture.accountPeerId, mediaBox: mediaBox, confirmation: confirmation, versions: versions)
        }, file: file, line: line)
    }

    /// The reply count of the thread rooted at `id` (its `ReplyThreadMessageAttribute`).
    private func replyCount(_ id: MessageId) -> Int32? {
        let attribute = self.fixture.message(id)?.attributes.first(where: { $0 is ReplyThreadMessageAttribute }) as? ReplyThreadMessageAttribute
        return attribute?.count
    }

    /// Thread 5 has two replies, 6 and 7. The server no longer has 6: it is deleted, and the root's reply count
    /// drops to 1, as `updateMessageThreadStats` does for a received channel deletion.
    func testAMissingReplyLeavesItsThreadOneReplyShorter() {
        let group = self.seedSupergroup(340)
        let root = self.messageId(group, 5)
        self.store(root, threadId: 1, attributes: [ReplyThreadMessageAttribute(count: 2, latestUsers: [], commentsPeerId: nil, maxMessageId: 7, maxReadMessageId: nil)])
        self.store(self.messageId(group, 6), threadId: 5)
        self.store(self.messageId(group, 7), threadId: 5)
        XCTAssertEqual(self.replyCount(root), 2, "precondition")

        let deleted = self.applyMissing([self.messageId(group, 6)])

        XCTAssertEqual(deleted, [self.messageId(group, 6)])
        XCTAssertNil(self.fixture.message(self.messageId(group, 6)))
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 7)))
        XCTAssertEqual(self.replyCount(root), 1, "the thread still counts the deleted reply: the channel message was deleted as plain storage, not as a received channel deletion")
    }

    /// Message 8 is the anchor of an ephemeral replacement (`EphemeralReplacementMessageAttribute`, the
    /// replacement stored in `Namespaces.Message.EphemeralAnchored`). The server no longer has 8: the
    /// replacement is deleted with it.
    func testAMissingAnchorTakesItsEphemeralReplacementWithIt() {
        let group = self.seedSupergroup(341)
        let anchor = self.messageId(group, 8)
        let replacement = MessageId(peerId: group, namespace: Namespaces.Message.EphemeralAnchored, id: 1)
        self.store(replacement, threadId: 1)
        self.store(anchor, threadId: 1, attributes: [EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: replacement, receiverId: 0)])
        XCTAssertNotNil(self.fixture.message(replacement), "precondition")

        let deleted = self.applyMissing([anchor])

        XCTAssertEqual(deleted, [anchor])
        XCTAssertNil(self.fixture.message(anchor))
        XCTAssertNil(self.fixture.message(replacement), "the anchor's ephemeral replacement outlived it: the channel message was deleted as plain storage, not as a received channel deletion")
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

Expected: GREEN at HEAD. To see that they bite (optional, local only, never committed): replace
`_internal_deleteMessages(transaction: transaction, mediaBox: mediaBox, ids: channelIds)` in
`StoredMessageConfirmation.swift` with `transaction.deleteMessages(channelIds, forEachMedia: nil)`; both tests fail on
their last assertion. Revert.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 492 tests (+4 from the G-A fix round, +4 from the G-B fix round) and `//submodules/Postbox:PostboxTests` 209 (441 and 193 at HEAD 2ffe3d39aa).

+2 tests (`ConfirmationChannelDeletionTests`).

## Risks

- If a later task changes `applyStoredMessageConfirmation`'s signature, update `applyMissing` here the same way as
  `StoredMessageConfirmationTests.apply`.

## Commit message

```
TelegramCore tests: tell the confirmation's channel deletion from a plain delete

A channel message the server no longer has is deleted as a received channel
deletion: its thread counts one reply less and an ephemeral replacement
anchored to it goes too. The existing test only checked that it was gone.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
