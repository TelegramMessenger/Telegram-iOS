import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// The owner's ruling on M6b's P4 ("Keep local folder", both paths): while a grouped-peers (archive) entry of a chat
/// is queued, a chat-list page keeps the chat's stored folder, as the pinned chats keep a queued local change. Found by
/// the truth sessions (old small 165: the archive's page, requested before the local unarchive reached the server, was
/// written after it and put the chat back in the archive).
final class ArchivePageKeepsLocalFolderTests: StateSyncTestCase {
    private let archiveHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    private func group(_ peerId: PeerId) -> PeerGroupId? {
        return self.fixture.transaction { transaction -> PeerGroupId? in
            return transaction.getPeerChatListIndex(peerId)?.0
        } ?? nil
    }

    /// The chat is archived; the app moves it back to the root list (the entry stays queued: no loop runs); the
    /// archive's page, produced before the server had the move, still lists it. The chat stays in the root list.
    /// Before, the page wrote the archive over the local move.
    func testAnArchivePageKeepsAQueuedLocalUnarchive() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.launchIdle()
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(user, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: nil))
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: self.archiveHole)
        }
        XCTAssertEqual(self.group(user), Namespaces.PeerGroup.archive)
        self.fixture.transaction { transaction -> Void in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: user, groupId: .root)
        }
        XCTAssertEqual(self.group(user), .root)

        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, folderId: 1)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate + 10, text: "top")],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate, seq: 10))))
        let _ = self.fixture.wait(fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: Namespaces.PeerGroup.archive, hole: self.archiveHole) |> map { _ -> Bool in } |> then(Signal<Bool, NoError>.single(true)))

        XCTAssertTrue(self.server.requestNames.contains(Name.getDialogs), "no page: \(self.server.requestNames)")
        XCTAssertEqual(self.group(user), .root, "the archive's page wrote the archive over a queued local unarchive")
    }

    private let rootHole = ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.Empty, id: PeerId.Id._internalFromInt64Value(0)), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32.max - 1))

    private func dialogs(folderId: Int32?) -> Api.messages.Dialogs {
        return StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, folderId: folderId)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate + 10, text: "top")],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )
    }

    private func folderUpdate(folderId: Int32, pts: Int32) -> Api.Updates {
        return StateSyncApi.updates([.updateFolderPeers(.init(folderPeers: [.folderPeer(.init(peer: StateSyncApi.peerUser(200), folderId: folderId))], pts: pts, ptsCount: 1))], date: self.baseDate + 20, seq: 0)
    }

    private func chatListHoleFill(_ groupId: PeerGroupId, _ hole: ChatListHole) -> Signal<Bool, NoError> {
        return fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: groupId, hole: hole) |> map { _ -> Bool in } |> then(Signal<Bool, NoError>.single(true))
    }

    /// The owner's ruling on seed 165 ("Skip folders changed since request"), in its order: the archive's page goes
    /// out; the app unarchives the chat; the move is answered and its entry removed; the server's folder update arrives;
    /// then the page, produced before, is written. The chat stays in the root list: its folder changed after the page
    /// was requested. Before, with no entry queued any more, the page put it back in the archive.
    func testAnArchivePageRequestedBeforeAnAnsweredUnarchiveKeepsTheRootList() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.launchIdle()
        self.fixture.transaction { transaction -> Void in
            transaction.updatePeerChatListInclusion(user, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: nil))
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: self.archiveHole)
        }
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate, seq: 10))))
        let finished = self.fixture.observe(self.chatListHoleFill(Namespaces.PeerGroup.archive, self.archiveHole))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs), "no page: \(self.server.requestNames)")

        self.fixture.transaction { transaction -> Void in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: user, groupId: .root)
            var indices: [Int32] = []
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeGroupedPeers, { entry in
                indices.append(entry.tagLocalIndex)
                return true
            })
            for index in indices {
                let _ = transaction.operationLogRemoveEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeGroupedPeers, tagLocalIndex: index)
            }
        }
        self.server.push(self.folderUpdate(folderId: 0, pts: 101))
        self.fixture.eventually { self.fixture.accountState()?.state?.pts == 101 }
        XCTAssertEqual(self.group(user), .root)

        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.dialogs(folderId: 1))))
        finished.wait { !$0.isEmpty }

        XCTAssertEqual(self.group(user), .root, "an archive page requested before the unarchive put the chat back in the archive")
    }

    /// The same for a server's folder update alone: the root list's page goes out; another device archives the chat,
    /// pushed and applied; the page, produced before, lists the chat in the root list. The chat stays archived.
    func testAPageRequestedBeforeAServerFolderUpdateKeepsTheUpdatedFolder() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.launchIdle()
        XCTAssertEqual(self.group(user), .root)
        self.server.on(Name.getDialogs, .hold)
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 101, qts: 5, date: self.baseDate, seq: 10))))
        let finished = self.fixture.observe(self.chatListHoleFill(.root, self.rootHole))
        XCTAssertTrue(self.server.waitForRequest(Name.getDialogs), "no page: \(self.server.requestNames)")

        self.server.push(self.folderUpdate(folderId: 1, pts: 101))
        self.fixture.eventually { self.group(user) == Namespaces.PeerGroup.archive }

        XCTAssertTrue(self.server.release(Name.getDialogs, with: .result(self.dialogs(folderId: nil))))
        finished.wait { !$0.isEmpty }

        XCTAssertEqual(self.group(user), Namespaces.PeerGroup.archive, "a root page requested before the server's folder update moved the chat back")
    }

    /// With no entry queued the page writes the server's folder, as before.
    func testAnArchivePageWithNoQueuedEntryWritesTheServersFolder() {
        let user = self.seedUserChat(200)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 10, authorId: user, text: "top")
        self.launchIdle()
        self.fixture.transaction { transaction -> Void in
            transaction.addChatListHole(groupId: Namespaces.PeerGroup.archive, hole: self.archiveHole)
        }
        XCTAssertEqual(self.group(user), .root)

        self.server.on(Name.getDialogs, .result(StateSyncApi.dialogs(
            dialogs: [StateSyncApi.dialog(peer: StateSyncApi.peerUser(200), topMessage: 10, folderId: 1)],
            messages: [StateSyncApi.privateMessage(id: 10, peerUserId: 200, fromUserId: 200, date: self.baseDate + 10, text: "top")],
            users: [StateSyncApi.user(id: 200, firstName: "U200")]
        )))
        self.server.on(Name.getPinnedDialogs, .result(StateSyncApi.peerDialogs(state: StateSyncApi.state(pts: 100, qts: 5, date: self.baseDate, seq: 10))))
        let _ = self.fixture.wait(fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: Namespaces.PeerGroup.archive, hole: self.archiveHole) |> map { _ -> Bool in } |> then(Signal<Bool, NoError>.single(true)))

        XCTAssertEqual(self.group(user), Namespaces.PeerGroup.archive)
    }
}
