# A3: a history fill's peer merge never lets a min copy replace a full copy

Area A (history fill and Postbox). Plan order: area D, then A1, A2, **A3**, A4, then area B, then area C.
Owner decision **D3** (2026-10-15). Follow-up "Min-user merge"
(`docs/superpowers/plans/2026-10-14-state-sync-foundation/followups.md`, differenceTooLong section); the merge
was added in 43be6ba785.
Apply: `python3 docs/superpowers/plans/2026-10-15-state-sync-followups/apply_task.py <repo root> A3 --tests`, run
`bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test` (RED below), then `... A3 --prod`,
run it again (GREEN).

## Goal

A fill with candidates merges the peers of its own answer with those of its confirmation, the newer answer, and
writes that one set everywhere (the store transaction and the follow-up). From this task on, a min copy in the
confirmation never replaces a full copy of the same peer from the answer; otherwise the newer copy still wins.

## Today (HEAD 2ffe3d39aa)

- `Holes.swift:1278-1282`, inside `store`: `let peers = confirmation.map { parsedPeers.union(with: $0.peers) } ??
  parsedPeers`. `AccumulatedPeers.union(with:)` (`Holes.swift:67-81`) takes the argument's copy of every user
  (`users`), chat (`chats`) and parsed peer (`peers`).
- The two sides are built differently: the fill's `parsedPeers` with `AccumulatedPeers(transaction:chats:users:)`
  (`Holes.swift:26-38`, chats merged with the stored peer via `mergeGroupOrChannel`), the confirmation's with
  `AccumulatedPeers(chats:users:)` (`StoredMessageConfirmation.swift:106`, parse only: `parseTelegramGroupOrChannel`).
- `updatePeers(transaction:accountPeerId:peers:)` (`UpdatePeers.swift:142-210`) merges each `Api.User` with the
  STORED user (`TelegramUser.merge`, `TelegramUser.swift:200-333`): a min user (`flags.20`) keeps the stored
  name and access hash (`accessHash = lhs.accessHash ?? rhs` unless rhs is `.personal`). Chats go through
  `peers.peers` and `updatePeersCustom(... { _, updated in updated })`, no merge: a min channel parsed on its own
  (`.genericPublic` access hash, `ApiGroupOrChannel.swift:201-217`) replaces the stored channel outright.
- So when the answer carries a full copy and the confirmation a min copy, the merged set keeps the min copy and
  the full copy is never written: the user keeps an older stored name/access hash, a channel loses its full data.
- `union(with:)` has other callers outside this region (`Holes.swift:338` in `withResolvedAssociatedMessages`,
  `StoredMessageConfirmation.swift:278`): leave it as it is.

## Design

- **New method, used at this one site**: `AccumulatedPeers.unionKeepingFullCopies(with:)` in a new file
  `AccumulatedPeersFullCopies.swift`: `union(with:)`, then for every id where `other`'s copy is min and `self`'s
  copy is full, `self`'s copy is put back (`users`; for chats both `chats` and the parsed `peers` entry).
- **Min / full**:
  - user: min = `.user` with `flags.20`; full = `.user` without it.
  - chat: min = `.channel` or `.community` with `flags.12`; full = `.chat` (basic groups have no min copies), or
    `.channel` / `.community` without `flags.12`.
  - Written with `if case` rather than `switch`, so a future case of `Api.User`/`Api.Chat` neither breaks the
    build nor triggers "default will never be executed" under `-warnings-as-errors`.
- **Decision (controller, 2026-10-16; the owner is told): the rule covers channels and communities too.** D3 names
  users; channels and communities have min copies too, are merged at the same site, and lose more (no merge at all),
  so the same rule covers them. The two halves are separate mutating helpers called from `unionKeepingFullCopies`
  (`keepFullUsers(of:over:)`, `keepFullChats(of:over:)`), so **restricting the rule to users is a one-line change:
  delete the line `result.keepFullChats(of: self, over: other)`** (the helper and the chat predicates then go unused,
  which Swift does not warn about; the first test's channel assertions go with it). Everything else
  that is newer wins, as D3 says: a full copy over a min one, a forbidden chat over a full one, and an empty user
  (`userEmpty` is not a min copy). Rejected: treating `userEmpty` as "not full" (D3 says the newer copy wins
  otherwise).
- The comment above the merge is updated in the same replacement (it said "`union` keeps the argument's copy").
- Rejected: changing `union(with:)` itself (two other callers outside this region, where neither side is
  guaranteed newer); fixing `applyStoredMessageConfirmation`'s own `updatePeers(confirmation.peers)` write
  (`StoredMessageConfirmation.swift:343`, area B's file): the fill's final `updatePeers(peers)` in the same
  transaction, and the follow-up's, write the merged set after it, so the stored result is the full copy anyway.

## Edits

1. **New file** `submodules/TelegramCore/Sources/State/AccumulatedPeersFullCopies.swift` (full code below):
   `extension AccumulatedPeers { func unionKeepingFullCopies(with:) }` and four private predicates. It uses
   `internal import TelegramApi` like every TelegramCore file that touches `Api`.
2. `submodules/TelegramCore/Sources/State/Holes.swift`, one replacement. Old: `:1278-1282` (the four-line comment
   and `let peers = confirmation.map { parsedPeers.union(with: $0.peers) } ?? parsedPeers`). New: the comment
   reworded and `parsedPeers.unionKeepingFullCopies(with: $0.peers)`.

### New file `AccumulatedPeersFullCopies.swift`

```swift
import Foundation
import Postbox
internal import TelegramApi

extension AccumulatedPeers {
    /// `union(with:)` for two answers carrying the same peers, `other` the newer one (owner decision D3,
    /// 2026-10-15): `other`'s copy of a peer wins, except that a min copy never replaces a full copy of the
    /// same peer. A min copy (`user` flags.20; `channel` or `community` flags.12) is what the server sends where
    /// the account may not see the full peer. Written over a full copy it loses data: a min user is merged with
    /// the STORED user (`TelegramUser.merge` keeps the stored name and access hash, which can be older than the
    /// full copy), and a min chat, parsed on its own, replaces the full chat outright (`updatePeers` writes
    /// `peers` without a merge).
    ///
    /// D3 names users. Channels and communities have min copies too and get the same rule here: a decision
    /// (2026-10-16) beyond D3's letter, made because they are merged at the same site and lose more (a min chat
    /// replaces the full chat outright). Deleting the one `keepFullChats` line below restricts the rule to
    /// users. Anything else that is newer wins, as D3 says: a full copy over a min one, a forbidden chat over a
    /// full one, and an empty user (`userEmpty`), which is not a min copy.
    func unionKeepingFullCopies(with other: AccumulatedPeers) -> AccumulatedPeers {
        var result = self.union(with: other)
        result.keepFullUsers(of: self, over: other)
        // Channels and communities: a decision beyond D3's letter (see above). Deleting this one line restricts
        // the rule to users, as D3 is worded.
        result.keepFullChats(of: self, over: other)
        return result
    }

    /// Puts back `older`'s full copy of every user that `newer` carries only as a min copy.
    private mutating func keepFullUsers(of older: AccumulatedPeers, over newer: AccumulatedPeers) {
        for (id, user) in newer.users {
            if accumulatedUserIsMin(user), let current = older.users[id], accumulatedUserIsFull(current) {
                self.users[id] = current
            }
        }
    }

    /// Puts back `older`'s full copy of every channel or community that `newer` carries only as a min copy, in
    /// `chats` and in the parsed `peers`.
    private mutating func keepFullChats(of older: AccumulatedPeers, over newer: AccumulatedPeers) {
        for (id, chat) in newer.chats {
            if accumulatedChatIsMin(chat), let current = older.chats[id], accumulatedChatIsFull(current) {
                self.chats[id] = current
                if let currentPeer = older.peers[id] {
                    self.peers[id] = currentPeer
                }
            }
        }
    }
}

/// A min copy of a user: `user` with `min` (flags.20).
private func accumulatedUserIsMin(_ user: Api.User) -> Bool {
    if case let .user(userData) = user {
        return (userData.flags & (1 << 20)) != 0
    }
    return false
}

/// A full copy of a user: `user` without `min`.
private func accumulatedUserIsFull(_ user: Api.User) -> Bool {
    if case let .user(userData) = user {
        return (userData.flags & (1 << 20)) == 0
    }
    return false
}

/// A min copy of a chat: `channel` or `community` with `min` (flags.12).
private func accumulatedChatIsMin(_ chat: Api.Chat) -> Bool {
    if case let .channel(channelData) = chat {
        return (channelData.flags & (1 << 12)) != 0
    }
    if case let .community(communityData) = chat {
        return (communityData.flags & (1 << 12)) != 0
    }
    return false
}

/// A full copy of a chat: a basic group (`chat`, which has no min copies), or a `channel` or `community`
/// without `min`.
private func accumulatedChatIsFull(_ chat: Api.Chat) -> Bool {
    if case .chat = chat {
        return true
    }
    if case let .channel(channelData) = chat {
        return (channelData.flags & (1 << 12)) == 0
    }
    if case let .community(communityData) = chat {
        return (communityData.flags & (1 << 12)) == 0
    }
    return false
}
```

### `Holes.swift` replacement (new text)

```swift
                        // The confirmation answered after the fill's own request: where both carry a peer,
                        // its copy is the newer one and wins, except that a min copy never replaces a full
                        // copy (owner decision D3, AccumulatedPeersFullCopies.swift). Every write of the
                        // fill's peers uses this one set, the follow-up's later transactions included, so the
                        // older copy is never written over the newer one.
                        let peers = confirmation.map { parsedPeers.unionKeepingFullCopies(with: $0.peers) } ?? parsedPeers
```

## Tests

New file `submodules/TelegramCore/Tests/StateSync/HistoryFillPeerMergeTests.swift`. The discriminator: the
seeded user 500 is stored as "U500" with access hash `.personal(1)` (`seedUserChat`). If the min copy wins the
merge, `TelegramUser.merge` keeps "U500"/`.personal(1)`; if the full copy wins, "From the fill"/`.personal(77)`.
Channel 900 is not stored beforehand: whichever copy wins is stored as parsed.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getHistory = "messages.getHistory"
private let getMessages = "messages.getMessages"

/// Api values only these tests need.
private enum PeerMergeApi {
    /// `user#b1b8cc83` as `StateSyncApi.user`, with `min` (flags.20): the copy the server sends where the
    /// account may not see the full user. `TelegramUser.merge` keeps the stored user's name and access hash
    /// for it.
    static func minUser(id: Int64, accessHash: Int64, firstName: String) -> Api.User {
        let flags: Int32 = (1 << 0) | (1 << 1) | (1 << 20)
        return .user(.init(flags: flags, flags2: 0, id: id, accessHash: accessHash, firstName: firstName, lastName: nil, username: nil, phone: nil, photo: nil, status: nil, botInfoVersion: nil, restrictionReason: nil, botInlinePlaceholder: nil, langCode: nil, emojiStatus: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, botActiveUsers: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedCommunityId: nil))
    }

    /// `channel#d49f34c6` as `StateSyncApi.broadcastChannel`, with `min` (flags.12). Parsed on its own
    /// (`parseTelegramGroupOrChannel`), its access hash is `.genericPublic`.
    static func minBroadcastChannel(id: Int64, accessHash: Int64, title: String) -> Api.Chat {
        let flags: Int32 = (1 << 5) | (1 << 12) | (1 << 13)
        return .channel(.init(flags: flags, flags2: 0, id: id, accessHash: accessHash, title: title, username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil))
    }
}

/// How a history fill merges the peers of its answer with those of its confirmation (owner decision D3,
/// 2026-10-15). The confirmation answered later, so its copy of a peer wins, except that a min copy never
/// replaces a full copy. The fills are driven directly, as ManagedMessageHistoryHoles starts them; no state
/// manager runs.
final class HistoryFillPeerMergeTests: StateSyncTestCase {
    /// The fill's answer carries user 500 and channel 900 in full; the confirmation of candidate 11 carries
    /// min copies of both. The full copies are stored. Before D3 the min copies won the merge: the user's was
    /// then merged with the stored "U500" (a min copy keeps the stored name and access hash) and the channel's
    /// replaced the full copy outright.
    func testMinCopiesInTheConfirmationNeverReplaceTheFillsFullCopies() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        let channelId = StateSyncFixture.channelPeerId(900)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ], chats: [StateSyncApi.broadcastChannel(id: 900, accessHash: 77, title: "From the fill")], users: [StateSyncApi.user(id: 500, accessHash: 77, firstName: "From the fill")])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 11, peerUserId: 500, fromUserId: 500, date: self.baseDate + 11)
        ], chats: [PeerMergeApi.minBroadcastChannel(id: 900, accessHash: 99, title: "From the confirmation")], users: [PeerMergeApi.minUser(id: 500, accessHash: 99, firstName: "From the confirmation")])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        let user = self.fixture.peer(peerId) as? TelegramUser
        XCTAssertEqual(user?.firstName, "From the fill", "the confirmation's min copy of the user replaced the fill's full copy")
        XCTAssertEqual(user?.accessHash, .personal(77))
        let channel = self.fixture.peer(channelId) as? TelegramChannel
        XCTAssertEqual(channel?.title, "From the fill", "the confirmation's min copy of the channel replaced the fill's full copy")
        XCTAssertEqual(channel?.accessHash, .personal(77))
    }

    /// Pin: a full copy in the confirmation wins over the fill's min copy, as before D3 (the newer copy wins).
    func testFullCopyInTheConfirmationReplacesTheFillsMinCopy() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let peerId = self.seedUserChat(500)
        self.storeHistoryFillMessages(peerId: peerId, ids: [10, 11])
        self.addHistoryFillHole(peerId)
        self.server.on(getHistory, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 10, peerUserId: 500, fromUserId: 500, date: self.baseDate + 10)
        ], users: [PeerMergeApi.minUser(id: 500, accessHash: 77, firstName: "From the fill")])))
        self.server.on(getMessages, .result(StateSyncApi.messages([
            StateSyncApi.privateMessage(id: 11, peerUserId: 500, fromUserId: 500, date: self.baseDate + 11)
        ], users: [StateSyncApi.user(id: 500, accessHash: 99, firstName: "From the confirmation")])))

        let _ = self.runHistoryFill(peerInput: .direct(peerId: peerId, threadId: nil), direction: self.downwardFillDirection(peerId))

        XCTAssertEqual(self.server.requestNames, [getHistory, getMessages])
        let user = self.fixture.peer(peerId) as? TelegramUser
        XCTAssertEqual(user?.firstName, "From the confirmation")
        XCTAssertEqual(user?.accessHash, .personal(99))
    }
}
```

### Expected RED (tests applied, production not yet)

The file compiles before the production edit (existing API only).

| Test | Before A3 `--prod` |
|---|---|
| `testMinCopiesInTheConfirmationNeverReplaceTheFillsFullCopies` | fails: `firstName` is `"U500"`, not `"From the fill"` ("the confirmation's min copy of the user replaced the fill's full copy"); `accessHash` is `.personal(1)`, not `.personal(77)`; channel `title` is `"From the confirmation"` ("the confirmation's min copy of the channel replaced the fill's full copy"); channel `accessHash` is `.genericPublic(99)` |
| `testFullCopyInTheConfirmationReplacesTheFillsMinCopy` | passes (pin: the newer full copy wins; must stay green) |

After `--prod` both pass, and `testConfirmationPeersAreStoredOverTheAnswerPeers` (HistoryFillReconciliationTests,
full copies on both sides: the confirmation's wins) stays green unchanged.

## Expected count

In plan order (D1-D5, A1-A4, B1-B5, C1-C9, E1; revised 2026-10-16): after this task `//submodules/TelegramCore:TelegramCoreTests` has 453 tests and `//submodules/Postbox:PostboxTests` 204 (441 and 193 at HEAD 2ffe3d39aa).

+2 tests (`HistoryFillPeerMergeTests`) in `//submodules/TelegramCore:TelegramCoreTests`.

## Risks

- **The fill's full copy is older than the confirmation's min copy.** Keeping it can lose a field the min copy
  carries newer (a min user's `apply_min_photo` photo, a channel's verified flag). D3 chose the full copy; the
  next full copy from anywhere corrects those fields.
- The chats part is a decision beyond D3's letter (see Design); if the owner vetoes it, delete the one line
  `result.keepFullChats(of: self, over: other)` and the channel assertions of the first test.
- Only the fill's merge changes. `applyStoredMessageConfirmation` still writes `confirmation.peers` first inside
  the same transaction (min copies included); the fill's own `updatePeers(peers)` comes after it and wins. A
  confirmation outside the fill (reset, chat-list fill) is unchanged.
- Swift 6.4 shape: no closures.

## Commit message

```
TelegramCore: a min copy in a fill's confirmation never replaces the answer's full copy

A history fill with candidates merges its answer's peers with its
confirmation's, the newer, and writes that set everywhere. A min user in the
confirmation used to win over the answer's full user and was then merged
with the older stored copy; a min channel replaced the full one outright.
The merge now keeps the full copy of a user, channel or community when the
newer copy is min; otherwise the newer copy still wins (D3).

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
