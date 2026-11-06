# S1: `StoreMessage(updating:attributes:tags:)` replaces the replay's identical-field rebuilds

Area FS, task 2 of 2 (stage 5 task 7 of 7, the last, after F1). Mechanism: JSON only (`tasks-FS.json`, entry `S1`):
eight replacements, one new production file and one new test file. The design is `design.md` 1.9, 2/S1 (the
classification table T1-T8), 5.2, 7 (hazards 3, 8, 13) and 9.8; this page does not re-decide anything they fix.

## Goal

Spec 4.4: the replay's `transaction.updateMessage` closures that rebuild a stored message only to change its
attributes or tags call one helper, `StoreMessage(updating:attributes:tags:)`, instead of the 15-argument initializer
with every other field copied by hand; the one rebuild that changes the media stays full and says why.

## Today (061f30d1d8, `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`)

`grep -n "StoreMessage(" StateReplay.swift` at the base gives exactly eight constructions, all inside
`transaction.updateMessage` closures, all with `customStableId: nil` and the stored message's `globallyUniqueId`,
`groupingKey`, `threadId`, `timestamp`, `StoreMessageFlags(flags)`, `globalTags`, `localTags`, `author?.id` and `text`.
After M1 the six case bodies live in the family files, at the base's indentation minus 8 (design 1.5); the two helpers
stay file-level functions of `StateReplay.swift` (M1 dropped their `private`). Lines on the scratch tree after F1:

| # | Base | Where after M1 (line on the tree after F1) | Rebuilt fields | Forward info today | Verdict |
|---|---|---|---|---|---|
| T1 | 249-265 | `upsertEphemeralReplacement`, `StateReplay.swift:85` (17 lines) | attributes | `currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)` in the argument | helper |
| T2 | 283-299 | `deleteEphemeralMessages`, `StateReplay.swift:119` (17 lines) | attributes | the same | helper |
| T3 | 1018, 1026 | `applyUpdateReadThread`, `StateReplay+Threads.swift:52`, `:60` | attributes | `let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)` | helper |
| T4 | 1280-1284, 1297 | `applyUpdateMessagesPinned`, `StateReplay+Messages.swift:405-409`, `:422` | tags | `var` + `if let forwardInfo { StoreMessageForwardInfo(forwardInfo) }`, then a blank line | helper |
| T5 | 1481-1484, 1492 | `applyUpdateMessageImpressionCount`, `+Messages:429-432`, `:440` | attributes | `var` + `if let` with the memberwise seven-field init | helper |
| T6 | 1657, 1683 | `applyUpdateMessageReactions`, `+Messages:452`, `:478` | attributes and tags | `let storeForwardInfo = …flatMap(StoreMessageForwardInfo.init)` | helper |
| T7 | 1690-1693, 1707-1723 | `applyUpdateAudioTranscription`, `+Messages:484-487`, `:501` (17 lines) | attributes | memberwise | helper |
| T8 | 1733-1736, 1753 | `applyUpdateExtendedMedia`, `+Messages:527-530`, `:547` | **media** | memberwise | stays full |

The memberwise form is the same value as `StoreMessageForwardInfo(_:)`, which is
`self.init(authorId: info.author?.id, sourceId: info.source?.id, sourceMessageId: info.sourceMessageId, date: info.date, authorSignature: info.authorSignature, psaType: info.psaType, flags: info.flags)`
(`Postbox/Sources/Message.swift:521-523`), and `var x; if let f = m.forwardInfo { x = StoreMessageForwardInfo(f) }` is
`m.forwardInfo.flatMap(StoreMessageForwardInfo.init)`. No other `StoreMessage(` construction exists in
`StateReplay*.swift` (check 3).

## Design

### The helper: new file `Sources/State/Sync/StoreMessage+Updating.swift` (exact text, design 1.9)

```swift
import Foundation
import Postbox

extension StoreMessage {
    /// `message` to store again with `attributes` and `tags` in place of its own and every other field as stored:
    /// no custom stable id, the forward info as `StoreMessageForwardInfo(_:)` builds it, the author's id. For the
    /// replay's `transaction.updateMessage` closures that change only attributes and tags.
    convenience init(updating message: Message, attributes: [MessageAttribute], tags: MessageTags) {
        self.init(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media)
    }
}
```

`StoreMessage` is a `public final class` in Postbox (`Message.swift:922`), so an initializer in an extension must be
`convenience` (as `StoreMessage_Telegram.swift:490` and `ProcessSecretChatIncomingDecryptedOperations.swift:572`).
`message.id` is a `MessageId`, which selects the designated `init(id: MessageId, …)` (`Message.swift:939`), as every
site does. The extension is internal; no `init(updating` exists in TelegramCore or Postbox before (check 10).

### The eight edits (the JSON's `old`/`new`, cut from the tree after F1, never typed by hand)

Each `old` starts at a distinctive context line and runs to the end of the rebuild, so it occurs exactly once in its
file when it is applied (the replacements apply in the JSON's order, T1 … T8; `apply_task.py --check` proves each
count is 1). Two traps the anchors avoid: T5, T7 and T8 share the identical four-line memberwise forward-info block
at the same indentation, and T4's and T6's one-line returns differ only in indentation, so T6's `old` alone would be
a substring of T4's line; each `old` therefore carries its own preceding line (`transaction.updateMessage(…)` with
the site's id, `var updatedReactions = …`, the `.active`/`.reverted` attribute line, or T8's return with
`media: media`, which is unique). T4's blank line after the forward-info block is `''` on the tree (C1 wrote every
whitespace-only line as `''`), so its `old` holds `\n\n`, not trailing spaces.

| # | Edit |
|---|---|
| T1, T2 | the 17-line `let message = StoreMessage(` … `)` → `let message = StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags)`, at its indentation (8 and 12) |
| T3 | delete the `let storeForwardInfo = …` line; the return → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
| T4 | delete `var storeForwardInfo…`, the `if let forwardInfo …` block and the blank line after it; the return → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: tags))` (`let attributes` stays: still read) |
| T5 | delete the four forward-info lines; the return → `…(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
| T6 | delete the `let storeForwardInfo` line; the return → `…(updating: currentMessage, attributes: attributes, tags: tags))` |
| T7 | delete the four forward-info lines; the 17-line return → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
| T8 | add above the return, at its indentation: `// A full rebuild: the media changes, and StoreMessage(updating:attributes:tags:) keeps the stored media.` |

The resulting diff (`git diff -U1` on the scratch tree after F1; the JSON is authoritative):

```diff
diff --git submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift
--- submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift
+++ submodules/TelegramCore/Sources/State/Sync/StateReplay+Messages.swift
@@ -404,7 +404,2 @@ extension ReplayContext {
             transaction.updateMessage(id, update: { currentMessage in
-                var storeForwardInfo: StoreMessageForwardInfo?
-                if let forwardInfo = currentMessage.forwardInfo {
-                    storeForwardInfo = StoreMessageForwardInfo(forwardInfo)
-                }
-
                 var tags = currentMessage.tags
@@ -421,3 +416,3 @@ extension ReplayContext {
 
-                return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
+                return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: tags))
             })
@@ -428,6 +423,2 @@ extension ReplayContext {
         transaction.updateMessage(id, update: { currentMessage in
-            var storeForwardInfo: StoreMessageForwardInfo?
-            if let forwardInfo = currentMessage.forwardInfo {
-                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
-            }
             var attributes = currentMessage.attributes
@@ -439,3 +430,3 @@ extension ReplayContext {
             }
-            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
+            return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))
         })
@@ -451,3 +442,2 @@ extension ReplayContext {
 
-            let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
             var attributes = currentMessage.attributes
@@ -477,3 +467,3 @@ extension ReplayContext {
 
-            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
+            return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: tags))
         })
@@ -483,6 +473,2 @@ extension ReplayContext {
         transaction.updateMessage(messageId, update: { currentMessage in
-            var storeForwardInfo: StoreMessageForwardInfo?
-            if let forwardInfo = currentMessage.forwardInfo {
-                storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)
-            }
             var attributes = currentMessage.attributes
@@ -500,19 +486,3 @@ extension ReplayContext {
 
-            return .update(StoreMessage(
-                id: currentMessage.id,
-                customStableId: nil,
-                globallyUniqueId: currentMessage.globallyUniqueId,
-                groupingKey: currentMessage.groupingKey,
-                threadId: currentMessage.threadId,
-                timestamp: currentMessage.timestamp,
-                flags: StoreMessageFlags(currentMessage.flags),
-                tags: currentMessage.tags,
-                globalTags: currentMessage.globalTags,
-                localTags: currentMessage.localTags,
-                forwardInfo: storeForwardInfo,
-                authorId: currentMessage.author?.id,
-                text: currentMessage.text,
-                attributes: attributes,
-                media: currentMessage.media
-            ))
+            return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))
         })
@@ -546,2 +516,3 @@ extension ReplayContext {
 
+            // A full rebuild: the media changes, and StoreMessage(updating:attributes:tags:) keeps the stored media.
             return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: currentMessage.attributes, media: media))
diff --git submodules/TelegramCore/Sources/State/Sync/StateReplay+Threads.swift submodules/TelegramCore/Sources/State/Sync/StateReplay+Threads.swift
--- submodules/TelegramCore/Sources/State/Sync/StateReplay+Threads.swift
+++ submodules/TelegramCore/Sources/State/Sync/StateReplay+Threads.swift
@@ -51,3 +51,2 @@ extension ReplayContext {
                 transaction.updateMessage(mainChannelMessage, update: { currentMessage in
-                    let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                     var attributes = currentMessage.attributes
@@ -59,3 +58,3 @@ extension ReplayContext {
                             attributes[j] = ReplyThreadMessageAttribute(count: attribute.count, latestUsers: attribute.latestUsers, commentsPeerId: attribute.commentsPeerId, maxMessageId: attribute.maxMessageId, maxReadMessageId: readMaxId)
-                            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
+                            return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))
                         }
diff --git submodules/TelegramCore/Sources/State/Sync/StateReplay.swift submodules/TelegramCore/Sources/State/Sync/StateReplay.swift
--- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift
+++ submodules/TelegramCore/Sources/State/Sync/StateReplay.swift
@@ -84,19 +84,3 @@ func upsertEphemeralReplacement(transaction: Transaction, anchorMessageId: Messa
         attributes.append(EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: replacementMessageId, receiverId: ephemeralAttribute.receiverId))
-        let message = StoreMessage(
-            id: currentMessage.id,
-            customStableId: nil,
-            globallyUniqueId: currentMessage.globallyUniqueId,
-            groupingKey: currentMessage.groupingKey,
-            threadId: currentMessage.threadId,
-            timestamp: currentMessage.timestamp,
-            flags: StoreMessageFlags(currentMessage.flags),
-            tags: currentMessage.tags,
-            globalTags: currentMessage.globalTags,
-            localTags: currentMessage.localTags,
-            forwardInfo: currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init),
-            authorId: currentMessage.author?.id,
-            text: currentMessage.text,
-            attributes: attributes,
-            media: currentMessage.media
-        )
+        let message = StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags)
         return .update(message)
@@ -118,19 +102,3 @@ func deleteEphemeralMessages(transaction: Transaction, peerId: PeerId, ids: [Int
             attributes.append(EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: attribute.replacementMessageId, receiverId: attribute.receiverId))
-            let message = StoreMessage(
-                id: currentMessage.id,
-                customStableId: nil,
-                globallyUniqueId: currentMessage.globallyUniqueId,
-                groupingKey: currentMessage.groupingKey,
-                threadId: currentMessage.threadId,
-                timestamp: currentMessage.timestamp,
-                flags: StoreMessageFlags(currentMessage.flags),
-                tags: currentMessage.tags,
-                globalTags: currentMessage.globalTags,
-                localTags: currentMessage.localTags,
-                forwardInfo: currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init),
-                authorId: currentMessage.author?.id,
-                text: currentMessage.text,
-                attributes: attributes,
-                media: currentMessage.media
-            )
+            let message = StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags)
             return .update(message)
```

### Why behaviour is identical

1. **Field for field.** The helper passes `id: message.id`, `customStableId: nil`, `globallyUniqueId`, `groupingKey`,
   `threadId`, `timestamp`, `StoreMessageFlags(message.flags)`, the given `tags`, `globalTags`, `localTags`,
   `message.forwardInfo.flatMap(StoreMessageForwardInfo.init)`, `message.author?.id`, `text`, the given `attributes`
   and `message.media`, with `message` = the closure's `currentMessage`. Against each site: T1, T2, T3, T5 and T7 pass
   `currentMessage.tags` and the new `attributes`; T4 passes its local `tags` and `attributes`
   (`= currentMessage.attributes`); T6 its local `tags` and the new `attributes`; every site passes
   `currentMessage.media`; the forward info is the same value (above). So each `.update` carries a `StoreMessage` with
   the same fields as before. The tags arguments, by site: `currentMessage.tags` ×5 (T1, T2, T3, T5, T7), `tags` ×2
   (T4, T6) (check 2).
2. **The forward info is now built later, and only on the `.update` path.** The deleted locals were computed at the top
   of the closure; T3, T4 and T6 can return `.skip` before their `.update`. They were pure reads of the `Message`
   (`forwardInfo`, `author` and `source` are stored `let`s of `Message` and `MessageForwardInfo`, `Message.swift:526-541`
   and `:703-704`; no transaction access), so building them inside the initializer, after the attribute work and only
   when the closure returns `.update`, is unobservable. Argument evaluation is pure on both sides.
3. **Removing the locals is required, not cosmetic** (design 1.9, hazard 13): left in place they are written and never
   read, which `-warnings-as-errors` rejects. Drafting negative control: with T5's four lines put back, the module
   typecheck fails with exactly `error: variable 'storeForwardInfo' was written to, but never read`.
4. **T8 stays full.** It replaces the media (`media: media`), and the helper keeps the stored media, so it cannot use it;
   it keeps its own forward-info block, which it still reads. Only the comment is added.
5. **No transaction call, closure, capture or control transfer changes.** The edits are inside the same closures; the
   `.skip` returns and `break loop`s are untouched; no new closure is formed (`StoreMessageForwardInfo.init` is passed
   to `Optional.flatMap` inside the helper, as T1-T3 and T6 did); nothing is captured that was not; no dispatch is
   added or removed (check 9).
6. **Name resolution.** `StoreMessage(updating:attributes:tags:)` is the only initializer of `StoreMessage` with the
   label `updating`, so no other overload competes; the `let message =` in T1 still shadows the function's `message`
   parameter only inside the closure, as before, and the right-hand side does not read it.
7. **Visibility and platforms.** The helper is internal; no public declaration changes; no persisted encoding is
   involved (a `StoreMessage` is an in-memory value handed to Postbox). The file is under `Sources/` (globbed), imports
   only Foundation and Postbox, and uses nothing availability-gated. Logs are untouched.

## Edits

From the worktree root:

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . S1 --check   # 8 replacements apply; 2 new files absent
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . S1 --tests   # the new test file
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . S1 --prod    # the 8 replacements and the helper
```

`git add submodules/TelegramCore/Sources/State/Sync/StoreMessage+Updating.swift submodules/TelegramCore/Tests/StateSync/StoreMessageUpdatingTests.swift`
before committing. The suite runs once, after `--prod`: the test names the helper, so it cannot compile before it
(design 2, stage 4's ruling 7).

## Tests

New file `submodules/TelegramCore/Tests/StateSync/StoreMessageUpdatingTests.swift` (+1), exact text:

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `StoreMessage(updating:attributes:tags:)`, the rebuild the replay's `transaction.updateMessage` closures use when
/// they change only a stored message's attributes and tags: every other field is the stored message's, exactly as the
/// full initializer those closures called before builds it from the same message.
final class StoreMessageUpdatingTests: StateSyncTestCase {
    func testUpdatingKeepsEveryFieldButTheAttributesAndTags() {
        let channel = self.seedChannel(300, pts: 50, storedMessageId: nil)
        let author = self.seedUserChat(2000)
        let forwardAuthor = self.seedUserChat(2001)
        let id = self.messageId(channel, 10)
        let forwardInfo = StoreMessageForwardInfo(authorId: forwardAuthor, sourceId: channel, sourceMessageId: self.messageId(channel, 5), date: self.baseDate - 10, authorSignature: "signature", psaType: "psa", flags: [])
        let stored = StoreMessage(id: id, customStableId: nil, globallyUniqueId: 77, groupingKey: 88, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [.file], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: author, text: "text", attributes: [ViewCountMessageAttribute(count: 5)], media: [TelegramMediaAction(action: .historyCleared)])
        // Stored and read back in one transaction, so that the forward info's author and the message's author resolve
        // to the seeded peers.
        let readBack = self.fixture.transaction { transaction -> Message? in
            let _ = transaction.addMessages([stored], location: .UpperHistoryBlock)
            return transaction.getMessage(id)
        }
        guard let message = readBack ?? nil else {
            XCTFail("the stored message was not read back")
            return
        }
        XCTAssertEqual(message.forwardInfo?.author?.id, forwardAuthor)
        XCTAssertEqual(message.author?.id, author)

        let attribute = ViewCountMessageAttribute(count: 9)
        let updated = StoreMessage(updating: message, attributes: [attribute], tags: [.pinned])
        // The initializer the replay's attribute and tag rebuilds called before, on the same message.
        let full = StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: [.pinned], globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: [attribute], media: message.media)

        // StoreMessage is not Equatable: field by field, each also against the stored value.
        guard case let .Id(updatedId) = updated.id, case let .Id(fullId) = full.id else {
            XCTFail("a rebuilt message has no full id")
            return
        }
        XCTAssertEqual(updatedId, fullId)
        XCTAssertEqual(updatedId, id)
        XCTAssertNil(updated.customStableId)
        XCTAssertNil(full.customStableId)
        XCTAssertEqual(updated.globallyUniqueId, full.globallyUniqueId)
        XCTAssertEqual(updated.globallyUniqueId, 77)
        XCTAssertEqual(updated.groupingKey, full.groupingKey)
        XCTAssertEqual(updated.groupingKey, 88)
        XCTAssertEqual(updated.threadId, full.threadId)
        XCTAssertEqual(updated.threadId, 1)
        XCTAssertEqual(updated.timestamp, full.timestamp)
        XCTAssertEqual(updated.timestamp, self.baseDate)
        XCTAssertEqual(updated.flags, full.flags)
        XCTAssertTrue(updated.flags.contains(.Incoming))
        XCTAssertEqual(updated.tags, full.tags)
        XCTAssertEqual(updated.tags, [.pinned])
        XCTAssertEqual(updated.globalTags, full.globalTags)
        XCTAssertEqual(updated.localTags, full.localTags)

        guard let updatedForwardInfo = updated.forwardInfo, let fullForwardInfo = full.forwardInfo else {
            XCTFail("a rebuilt message lost its forward info")
            return
        }
        XCTAssertEqual(updatedForwardInfo.authorId, fullForwardInfo.authorId)
        XCTAssertEqual(updatedForwardInfo.authorId, forwardAuthor)
        XCTAssertEqual(updatedForwardInfo.sourceId, fullForwardInfo.sourceId)
        XCTAssertEqual(updatedForwardInfo.sourceId, channel)
        XCTAssertEqual(updatedForwardInfo.sourceMessageId, fullForwardInfo.sourceMessageId)
        XCTAssertEqual(updatedForwardInfo.sourceMessageId, self.messageId(channel, 5))
        XCTAssertEqual(updatedForwardInfo.date, fullForwardInfo.date)
        XCTAssertEqual(updatedForwardInfo.date, self.baseDate - 10)
        XCTAssertEqual(updatedForwardInfo.authorSignature, fullForwardInfo.authorSignature)
        XCTAssertEqual(updatedForwardInfo.authorSignature, "signature")
        XCTAssertEqual(updatedForwardInfo.psaType, fullForwardInfo.psaType)
        XCTAssertEqual(updatedForwardInfo.psaType, "psa")
        XCTAssertEqual(updatedForwardInfo.flags, fullForwardInfo.flags)

        XCTAssertEqual(updated.authorId, full.authorId)
        XCTAssertEqual(updated.authorId, author)
        XCTAssertEqual(updated.text, full.text)
        XCTAssertEqual(updated.text, "text")
        XCTAssertEqual(updated.attributes.count, 1)
        XCTAssertTrue(updated.attributes.first === attribute)
        XCTAssertTrue(full.attributes.first === attribute)
        XCTAssertEqual(updated.media.count, 1)
        XCTAssertEqual(updated.media.count, full.media.count)
        if let updatedMedia = updated.media.first, let fullMedia = full.media.first {
            XCTAssertTrue(updatedMedia === fullMedia)
            XCTAssertTrue(updatedMedia is TelegramMediaAction)
        }
    }
}
```

The message is stored in a channel with `threadId: 1`, the fixture's own shape for a channel post
(`StateSyncFixture.storeMessage`), and read back in the same transaction, so that the message's and the forward info's
authors resolve to the seeded users (otherwise `author?.id` would read nil and the comparison would prove nothing).
Every field is compared between the helper and the old sites' full initializer called on the same message and, where
the stored message sets it, against the stored value too, so a helper that dropped or reordered a field fails
(`StoreMessage`, `StoreMessageId` and `StoreMessageForwardInfo` are not `Equatable`: the id is matched as `.Id`, the
forward info field by field, the attributes and media by identity). Mutation checks for the stage end: in a scratch
edit of the helper, `tags: message.tags`, `forwardInfo: nil`, `authorId: nil` or `media: []` each fail the test.

Harness coverage (design 6): no harness test reaches any of the eight sites (T4's `.UpdateMessagesPinned` is pushed
in `ChannelPollSiteTests` but not replayed); the new unit test pins the helper's fields against the full initializer.

## Expected count

TelegramCoreTests **546** (545 + 1), 0 failures.

## Equivalence checks

Run from the worktree root after the task, before committing (HEAD is the tree after F1; the new files are untracked,
hence `--untracked`). Each "before" was measured on the scratch composition `061f30d1d8` + V1 → F1 (with area M's
`move_M1.py`), where each grep was shown to detect what it claims. `$SR` is
`'submodules/TelegramCore/Sources/State/Sync/StateReplay*.swift'`, `$H` is
`submodules/TelegramCore/Sources/State/Sync/StoreMessage+Updating.swift`.

1. `git grep -h 'StoreMessage(updating: currentMessage' HEAD -- $SR | wc -l` — 0 before;
   `git grep --untracked -h 'StoreMessage(updating: currentMessage' -- $SR | wc -l` — 7 after.
2. `git grep --untracked -hoP 'StoreMessage\(updating: currentMessage, attributes: attributes, tags: \K[\w.]+(?=\))' -- $SR | sort | uniq -c`
   — `5 currentMessage.tags`, `2 tags`.
3. **Constructions, code lines only** (T8's comment names the helper):
   `git grep -hP '^(?!\s*//).*StoreMessage\(' HEAD -- $SR | wc -l` — 8 before; the same with `--untracked` and no
   `HEAD` — 8 after (7 helper calls and T8). `git grep -h 'StoreMessage(id: currentMessage.id' … | wc -l` — 5 before
   (T3-T6, T8), 1 after (T8); `git grep -hP 'StoreMessage\($' … | wc -l` — 3 before (T1, T2, T7), 0 after.
4. `git grep -h 'storeForwardInfo' HEAD -- $SR | wc -l` — 16 before; `git grep --untracked -n 'storeForwardInfo' -- $SR`
   — 3 after, all in `applyUpdateExtendedMedia` (T8's `var`, its assignment, its return).
5. `git grep -h 'flatMap(StoreMessageForwardInfo.init)' HEAD -- $SR | wc -l` — 4 before (T1, T2, T3, T6); after, over
   `$SR` and `$H`: 1 (the helper).
6. `git grep -hF 'StoreMessageForwardInfo(authorId: forwardInfo.author?.id' HEAD -- $SR | wc -l` — 3 before (T5, T7,
   T8), 1 after (T8); `git grep -hF 'StoreMessageForwardInfo(forwardInfo)' …` — 1 before (T4), 0 after.
7. `git grep --untracked -cF '// A full rebuild: the media changes, and StoreMessage(updating:attributes:tags:) keeps the stored media.' -- $SR`
   — `StateReplay+Messages.swift:1`.
8. `git diff --stat` — `StateReplay+Messages.swift | 39`, `StateReplay+Threads.swift | 3`, `StateReplay.swift | 36`:
   3 files changed, 8 insertions(+), 70 deletions(-) (the two new files are untracked); read `git diff` against the
   diff above.
9. **Hops unchanged.** `git grep -hP '^(?!\s*//).*(\.start\(\)|\.transaction \{|removeCachedResources)' HEAD -- $SR | wc -l`
   — 8 before and (with `--untracked`) after.
10. `git grep -nP 'init\(updating\b' HEAD -- submodules/TelegramCore submodules/Postbox` — none before (exit 1); after
    (`--untracked`, TelegramCore): the helper's line only.
11. `git grep --untracked -cP '(?<![\w.])(public|open)\s' -- $H submodules/TelegramCore/Tests/StateSync/StoreMessageUpdatingTests.swift`
    — none (exit 1); the pattern detects (`… HEAD -- submodules/TelegramCore/Sources/State/AccountStateManager.swift`
    gives 74).
12. Static test count: `git grep -hcP '^\s*func test\w*\(' HEAD -- submodules/TelegramCore/Tests | paste -sd+ - | bc`
    — 545 before; with `--untracked` and no `HEAD` — 546 after.

## Design deviations

None. Additions, named: the test also stores a media item (a `TelegramMediaAction`) and compares `media` by identity,
and asserts each compared field against the stored value as well as against the full initializer; the message lives
in a channel with `threadId: 1` (the fixture's known-good shape) rather than in a user chat.

## Commit message

```
TelegramCore: StoreMessage(updating:attributes:tags:) for the replay's attribute and tag rebuilds

Seven of the replay's transaction.updateMessage closures rebuilt the stored message with the full
15-argument StoreMessage initializer only to change its attributes or tags: the two ephemeral
replacement helpers, and the read-thread, pin, view-count, reaction and audio-transcription cases.
They now call StoreMessage(updating:attributes:tags:), which copies every other field as those
sites did: no custom stable id, the forward info as StoreMessageForwardInfo(_:) builds it (the
memberwise form two sites spelled out is the same value), the author's id, the stored media. The
forward-info locals they computed first are gone; they were pure reads of the message, and left in
place they would be unused. The extended-media case keeps its full rebuild, since it replaces the
media, and says so.

StoreMessageUpdatingTests compares every field of the helper's result with the full initializer's
on a stored message.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16)

On a scratch `git archive 061f30d1d8` copy (no Bazel build or test run), composed by `scratchpad/s5/fs/compose.sh`:
V1 → P1 → C1 → `move_M1.py` and M1's JSON (area M's, as published) → B1 → `move_F1.py` → S1:
- `--check`, `--tests`, `--prod` succeed; a second `--check` refuses (the new files exist). The JSON was generated
  (scratch `fs/tools/gen_FS.py`) from a tree whose M1 was a scratch simulation and regenerated from the tree with area
  M's real `move_M1.py`: the two JSON files are byte-identical;
- `xcrun swiftc -parse` passes on every `StateReplay*.swift`, `StoreMessage+Updating.swift` and the new test;
- the module typecheck (`check/tc/typecheck.py`, the build's flags with `-warnings-as-errors`): 768 files, exit 0, no
  diagnostic; `--sil`: exit 0; `--emit` then `--tests`: exit 0 (87 test files, only the three pre-existing warnings);
- negative control: T5's forward-info lines put back → exactly one error, `variable 'storeForwardInfo' was written to,
  but never read`;
- `StoreMessage+Updating.swift` is byte-identical to design 1.9's text;
- the checks above, measured before and after; the static test count is 546.

Checker (2026-10-16): the test's doc comment was rewrapped at 120 columns (its first line was 122); the words are
unchanged, in `tasks-FS.json` and in the code above. See `research-notes.md`.
