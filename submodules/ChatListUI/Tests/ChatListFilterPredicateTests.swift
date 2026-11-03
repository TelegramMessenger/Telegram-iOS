import XCTest
import TelegramCore
@testable import ChatListUI

// Saved Messages (the account's own chat) counts as a contact in a folder's chat types, as it does in TDLib
// (`DialogFilter::need_dialog`), whether or not the contact list holds the account itself (it comes and goes with the
// user objects the server sends for the account): a folder shows it when it includes Contacts, names it, or pins it,
// and no other folder does (issue #131).
final class ChatListFilterPredicateTests: XCTestCase {
    private let accountPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))

    private func userId(_ id: Int64) -> EnginePeer.Id {
        return EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
    }

    private func user(_ id: EnginePeer.Id) -> EnginePeer {
        return EnginePeer(TelegramUser(id: id, accessHash: nil, firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func folder(categories: ChatListFilterPeerCategories = [], excludeMuted: Bool = false, excludeRead: Bool = false, include: [EnginePeer.Id] = [], pinned: [EnginePeer.Id] = [], exclude: [EnginePeer.Id] = []) -> ChatListFilterData {
        var includePeers = ChatListFilterIncludePeers()
        for peerId in include {
            let _ = includePeers.addPeer(peerId)
        }
        for peerId in pinned.reversed() {
            let _ = includePeers.addPinnedPeer(peerId)
        }
        return ChatListFilterData(isShared: false, hasSharedLinks: false, categories: categories, excludeMuted: excludeMuted, excludeRead: excludeRead, excludeArchived: false, includePeers: includePeers, excludePeers: exclude, color: nil)
    }

    // Whether the folder's list shows Saved Messages, with the account itself in the contact list or not.
    private func showsSavedMessages(_ data: ChatListFilterData, isMuted: Bool = false, isUnread: Bool = true) -> [Bool] {
        let predicate = chatListFilterPredicate(filter: data, accountPeerId: self.accountPeerId)
        let peer = self.user(self.accountPeerId)._asPeer()
        return [false, true].map { isContact in
            return predicate.includes(peer: peer, groupId: .root, isRemovedFromTotalUnreadCount: isMuted, isUnread: isUnread, isContact: isContact, messageTagSummaryResult: nil)
        }
    }

    private func showsUser(_ data: ChatListFilterData, _ peerId: EnginePeer.Id, isContact: Bool) -> Bool {
        let predicate = chatListFilterPredicate(filter: data, accountPeerId: self.accountPeerId)
        return predicate.includes(peer: self.user(peerId)._asPeer(), groupId: .root, isRemovedFromTotalUnreadCount: false, isUnread: true, isContact: isContact, messageTagSummaryResult: nil)
    }

    // MARK: - Chat types

    func testAContactsFolderShowsSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.contacts])), [true, true])
    }

    func testANonContactsFolderDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.nonContacts])), [false, false])
    }

    func testAGroupsFolderDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.groups])), [false, false])
    }

    func testAChannelsFolderDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.channels])), [false, false])
    }

    func testABotsFolderDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.bots])), [false, false])
    }

    func testAFolderOfAllButContactsDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.nonContacts, .groups, .channels, .bots])), [false, false])
    }

    func testAFolderOfAllChatTypesShowsSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: .all)), [true, true])
    }

    // MARK: - Chats named by the folder

    func testAFolderOfOtherChatsDoesNotShowSavedMessages() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(include: [self.userId(2)])), [false, false])
    }

    func testAFolderThatIncludesSavedMessagesShowsIt() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.groups], include: [self.accountPeerId])), [true, true])
    }

    func testAFolderThatExcludesSavedMessagesDoesNotShowIt() {
        XCTAssertEqual(self.showsSavedMessages(self.folder(categories: [.contacts], exclude: [self.accountPeerId])), [false, false])
    }

    func testAFolderThatPinsSavedMessagesListsItAsPinned() {
        // Postbox adds a folder's pinned chats itself; the predicate leaves them out of the rest of the list.
        let data = self.folder(categories: [.groups], pinned: [self.accountPeerId])
        XCTAssertEqual(chatListFilterPredicate(filter: data, accountPeerId: self.accountPeerId).pinnedPeerIds, [self.accountPeerId])
        XCTAssertEqual(self.showsSavedMessages(data), [false, false])
    }

    // MARK: - Flags

    func testAContactsFolderThatExcludesReadChatsDoesNotShowAReadSavedMessages() {
        let data = self.folder(categories: [.contacts], excludeRead: true)
        XCTAssertEqual(self.showsSavedMessages(data, isUnread: false), [false, false])
        XCTAssertEqual(self.showsSavedMessages(data, isUnread: true), [true, true])
    }

    func testAContactsFolderThatExcludesMutedChatsDoesNotShowAMutedSavedMessages() {
        let data = self.folder(categories: [.contacts], excludeMuted: true)
        XCTAssertEqual(self.showsSavedMessages(data, isMuted: true), [false, false])
        XCTAssertEqual(self.showsSavedMessages(data, isMuted: false), [true, true])
    }

    // MARK: - Other users keep their rules

    func testOtherUsersFollowTheirContactStatus() {
        let other = self.userId(2)
        XCTAssertTrue(self.showsUser(self.folder(categories: [.contacts]), other, isContact: true))
        XCTAssertFalse(self.showsUser(self.folder(categories: [.contacts]), other, isContact: false))
        XCTAssertTrue(self.showsUser(self.folder(categories: [.nonContacts]), other, isContact: false))
        XCTAssertFalse(self.showsUser(self.folder(categories: [.nonContacts]), other, isContact: true))
        XCTAssertFalse(self.showsUser(self.folder(categories: [.groups]), other, isContact: false))
        XCTAssertFalse(self.showsUser(self.folder(categories: [.groups]), other, isContact: true))
    }
}
