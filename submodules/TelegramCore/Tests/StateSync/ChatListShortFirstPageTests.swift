import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The owner (2026-11-10): "Do it, show the chats above". The chat list screen's window is the root list's top 50
/// entries (`ChatListNode`'s `.initial(count: 50)`); a top page shorter than that (a Clear Database launch: 46 chats for
/// `limit: 50`) puts the hole below the page inside the window. The chats above that hole are the list's top, known
/// without a gap, so `EngineChatList` shows them and is not loading; the next page fills the hole below them. A window
/// that is a hole at the very top (a fresh store, the archive after a reset) shows nothing and is loading, as before.
final class ChatListShortFirstPageTests: StateSyncTestCase {
    private let chatCount = 3

    private func chatPeerId(_ index: Int) -> PeerId {
        return StateSyncFixture.userPeerId(Int64(200 + index))
    }

    /// `chatCount` chats in the root list, chat i's one message at `baseDate + 100 * (i + 1)`, and no hole (the fresh
    /// store's top hole removed).
    private func seedRootChats() {
        self.fixture.seedPeers((0 ..< self.chatCount).map { StateSyncFixture.makeUser(id: self.chatPeerId($0), firstName: "U\($0)") })
        self.fixture.transaction { transaction -> Void in
            for hole in transaction.allChatListHoles(groupId: .root) {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
            for i in 0 ..< self.chatCount {
                transaction.updatePeerChatListInclusion(self.chatPeerId(i), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            }
        }
        for i in 0 ..< self.chatCount {
            self.fixture.storeMessage(peerId: self.chatPeerId(i), id: 10, timestamp: self.baseDate + Int32(100 * (i + 1)), authorId: self.chatPeerId(i), text: "m\(i)")
        }
    }

    private func addRootHole(timestamp: Int32, peerId: PeerId) {
        let hole = ChatListHole(index: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: timestamp))
        self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: .root, hole: hole)
        }
    }

    /// What the chat list screen reads first: the root list's top 50 entries.
    private func screenWindow() -> EngineChatList? {
        let view = self.fixture.wait(self.fixture.postbox.tailChatListView(groupId: .root, count: 50, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        return view.map { EngineChatList($0, accountPeerId: StateSyncFixture.accountPeerId) }
    }

    /// The raw window, lowest entry first as Postbox lists it: "m<peer>@<timestamp>" or "hole@<timestamp>".
    private func rawWindow() -> String {
        let view = self.fixture.wait(self.fixture.postbox.tailChatListView(groupId: .root, count: 50, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
        guard let view else {
            return "none"
        }
        let entries = view.entries.map { entry -> String in
            switch entry {
            case let .MessageEntry(data):
                return "m\(data.index.messageIndex.id.peerId.id._internalGetInt64Value())@\(data.index.messageIndex.timestamp)"
            case let .HoleEntry(hole):
                return "hole@\(hole.index.timestamp)"
            }
        }
        return "\(entries) earlier \(String(describing: view.earlierIndex)) later \(String(describing: view.laterIndex))"
    }

    func testAWindowWithoutAHoleShowsItsChats() {
        self.seedRootChats()
        guard let list = self.screenWindow() else {
            return
        }
        XCTAssertEqual(self.shownPeerIds(list), Set((0 ..< self.chatCount).map(self.chatPeerId)), "window: \(self.rawWindow())")
        XCTAssertFalse(list.isLoading)
    }

    private func shownPeerIds(_ list: EngineChatList) -> Set<PeerId> {
        return Set(list.items.map { $0.renderedPeer.peerId })
    }

    func testAWindowWhoseOnlyHoleIsBelowItsChatsShowsThem() {
        self.seedRootChats()
        self.addRootHole(timestamp: self.baseDate + 50, peerId: StateSyncFixture.userPeerId(300))
        guard let list = self.screenWindow() else {
            return
        }
        XCTAssertEqual(self.shownPeerIds(list), Set((0 ..< self.chatCount).map(self.chatPeerId)), "the chats above the hole are not shown; window: \(self.rawWindow())")
        XCTAssertFalse(list.isLoading, "the window's top is known, yet it is loading (the screen draws placeholders)")
        XCTAssertFalse(list.hasLater)
    }

    /// A hole at the very top (a fresh store's, the archive's after a reset): the window is that hole alone, nothing
    /// shows and it is loading, as before.
    func testAHoleAtTheTopShowsNothingAndLoads() {
        self.seedRootChats()
        self.addRootHole(timestamp: Int32.max - 1, peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)))
        guard let list = self.screenWindow() else {
            return
        }
        XCTAssertTrue(list.isLoading, "window: \(self.rawWindow())")
        XCTAssertTrue(list.items.isEmpty, "window: \(self.rawWindow())")
    }

    /// A hole between chats near the top: the window is the chats above it and the hole (Postbox samples a top window
    /// down to its first hole), so those chats show and the hole is filled below them.
    func testAHoleBetweenChatsShowsTheChatsAboveIt() {
        self.seedRootChats()
        // Between chat 0 (baseDate + 100) and chat 1 (baseDate + 200).
        self.addRootHole(timestamp: self.baseDate + 150, peerId: StateSyncFixture.userPeerId(300))
        guard let list = self.screenWindow() else {
            return
        }
        XCTAssertEqual(self.shownPeerIds(list), [self.chatPeerId(1), self.chatPeerId(2)], "window: \(self.rawWindow())")
        XCTAssertFalse(list.isLoading)
    }

    /// The scenario end to end: the account reset's page, shorter than the window and saying more follow (a slice),
    /// shows in the window at once, before any page fills the hole below it. On both paths (the core path's first
    /// launch writes its batch's page through the same reset).
    func testTheResetsShortPageShowsAtOnce() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let users = (0 ..< self.chatCount).map { i in StateSyncApi.user(id: 200 + Int64(i), firstName: "U\(i)") }
        self.startAccountReset(dialogs: StateSyncApi.dialogsSlice(count: 500,
            dialogs: (0 ..< self.chatCount).map { i in StateSyncApi.dialog(peer: StateSyncApi.peerUser(200 + Int64(i)), topMessage: 10) },
            messages: (0 ..< self.chatCount).map { i in self.incomingMessage(10, from: 200 + Int64(i), date: self.baseDate + Int32(100 * (i + 1))) },
            users: users))
        self.isUpdating.wait(timeout: 10.0) { $0.last == false && $0.count >= 2 }
        self.drainOperationQueue()
        let below = (self.fixture.transaction { $0.allChatListHoles(groupId: .root).max(by: { $0.index < $1.index }) }) ?? nil
        XCTAssertNotNil(below, "the reset's page left no hole below it")
        guard let list = self.screenWindow() else {
            return
        }
        // The page's lower bound hole sits at its lowest chat's own index (`lowerNonPinnedIndex`), which the window
        // stops at: that chat shows when the next page closes the hole, every chat above it at once.
        XCTAssertEqual(self.shownPeerIds(list), Set((1 ..< self.chatCount).map(self.chatPeerId)), "the reset's page is not shown; window: \(self.rawWindow())")
        XCTAssertFalse(list.isLoading)
    }
}
