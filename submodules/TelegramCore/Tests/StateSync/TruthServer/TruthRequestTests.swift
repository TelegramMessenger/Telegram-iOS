import Foundation
import XCTest
import TelegramApi
@testable import TelegramCore

/// `decodeTruthRequest` (TruthRequest.swift): the truth server reads each request from the bytes `ScriptedServer`
/// records. Every case is a round trip through the function builders the client itself uses.
final class TruthRequestTests: XCTestCase {
    private func decode<T>(_ name: String, _ function: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)) -> TruthRequest {
        return decodeTruthRequest(name: name, payload: function.1.makeData())
    }

    func testDecodesGetDifferenceWithAndWithoutLimits() {
        XCTAssertEqual(self.decode("updates.getDifference", Api.functions.updates.getDifference(flags: 0, pts: 100, ptsLimit: nil, ptsTotalLimit: nil, date: 5000, qts: 7, qtsLimit: nil)), .getDifference(pts: 100, ptsLimit: nil, ptsTotalLimit: nil, date: 5000, qts: 7))
        XCTAssertEqual(self.decode("updates.getDifference", Api.functions.updates.getDifference(flags: (1 << 0) | (1 << 1), pts: 100, ptsLimit: 50, ptsTotalLimit: 10, date: 5000, qts: 7, qtsLimit: nil)), .getDifference(pts: 100, ptsLimit: 50, ptsTotalLimit: 10, date: 5000, qts: 7))
        XCTAssertEqual(self.decode("updates.getDifference", Api.functions.updates.getDifference(flags: (1 << 0) | (1 << 2), pts: 3, ptsLimit: nil, ptsTotalLimit: 10000, date: 1, qts: 2, qtsLimit: 9)), .getDifference(pts: 3, ptsLimit: nil, ptsTotalLimit: 10000, date: 1, qts: 2))
    }

    /// Unread counters read here (plan 2b): the reads of contents and the read-alls, a topic's with its `top_msg_id`.
    func testDecodesTheCounterReads() {
        XCTAssertEqual(self.decode("messages.readMessageContents", Api.functions.messages.readMessageContents(id: [5, 7])), .readMessageContents(ids: [5, 7]))
        XCTAssertEqual(self.decode("channels.readMessageContents", Api.functions.channels.readMessageContents(channel: .inputChannel(.init(channelId: 300, accessHash: 1)), id: [9])), .channelsReadMessageContents(channelId: 300, ids: [9]))
        XCTAssertEqual(self.decode("messages.readMentions", Api.functions.messages.readMentions(flags: 1 << 0, peer: .inputPeerChannel(.init(channelId: 305, accessHash: 1)), topMsgId: 3)), .readMentions(peer: .channel(305), topMsgId: 3))
        XCTAssertEqual(self.decode("messages.readReactions", Api.functions.messages.readReactions(flags: 0, peer: .inputPeerChat(.init(chatId: 801)), topMsgId: nil, savedPeerId: nil)), .readReactions(peer: .chat(801), topMsgId: nil))
        XCTAssertEqual(self.decode("messages.readPollVotes", Api.functions.messages.readPollVotes(flags: 0, peer: .inputPeerUser(.init(userId: 201, accessHash: 1)), topMsgId: nil)), .readPollVotes(peer: .user(201), topMsgId: nil))
    }

    /// The refresh machine's entries (launch sync time, Part 4a), each with the hash it asked with.
    func testDecodesTheRefreshRequests() {
        XCTAssertEqual(self.decode("messages.getAvailableReactions", Api.functions.messages.getAvailableReactions(hash: 7)), .getAvailableReactions(hash: 7))
        XCTAssertEqual(self.decode("messages.getAttachMenuBots", Api.functions.messages.getAttachMenuBots(hash: 9)), .getAttachMenuBots(hash: 9))
        XCTAssertEqual(self.decode("help.getAppConfig", Api.functions.help.getAppConfig(hash: 3)), .getAppConfig(hash: 3))
        XCTAssertEqual(self.decode("contacts.getTopPeers", Api.functions.contacts.getTopPeers(flags: (1 << 2) | (1 << 17), offset: 0, limit: 24, hash: 0)), .getTopPeers(flags: (1 << 2) | (1 << 17), hash: 0))
    }

    func testDecodesGetChannelDifference() {
        let request = Api.functions.updates.getChannelDifference(flags: 0, channel: .inputChannel(.init(channelId: 300, accessHash: 1)), filter: .channelMessagesFilterEmpty, pts: 40, limit: 100)
        XCTAssertEqual(self.decode("updates.getChannelDifference", request), .getChannelDifference(channelId: 300, pts: 40, limit: 100))
    }

    func testDecodesGetHistoryForEachPeerKind() {
        XCTAssertEqual(self.decode("messages.getHistory", Api.functions.messages.getHistory(peer: .inputPeerUser(.init(userId: 200, accessHash: 1)), offsetId: 31, offsetDate: 0, addOffset: 0, limit: 100, maxId: 31, minId: 0, hash: 0)), .getHistory(peer: .user(200), offsetId: 31, addOffset: 0, limit: 100, maxId: 31, minId: 0))
        XCTAssertEqual(self.decode("messages.getHistory", Api.functions.messages.getHistory(peer: .inputPeerChat(.init(chatId: 800)), offsetId: 1, offsetDate: 0, addOffset: -100, limit: 100, maxId: 50, minId: 0, hash: 0)), .getHistory(peer: .chat(800), offsetId: 1, addOffset: -100, limit: 100, maxId: 50, minId: 0))
        XCTAssertEqual(self.decode("messages.getHistory", Api.functions.messages.getHistory(peer: .inputPeerChannel(.init(channelId: 300, accessHash: 1)), offsetId: 15, offsetDate: 0, addOffset: -50, limit: 100, maxId: Int32.max, minId: 1, hash: 0)), .getHistory(peer: .channel(300), offsetId: 15, addOffset: -50, limit: 100, maxId: Int32.max, minId: 1))
        XCTAssertEqual(self.decode("messages.getHistory", Api.functions.messages.getHistory(peer: .inputPeerSelf, offsetId: 0, offsetDate: 0, addOffset: 0, limit: 10, maxId: 0, minId: 0, hash: 0)), .getHistory(peer: .selfUser, offsetId: 0, addOffset: 0, limit: 10, maxId: 0, minId: 0))
    }

    func testDecodesGetMessagesIdsAndReplyTo() {
        let request = Api.functions.messages.getMessages(id: [.inputMessageID(.init(id: 11)), .inputMessageReplyTo(.init(id: 12)), .inputMessageID(.init(id: 13))])
        XCTAssertEqual(self.decode("messages.getMessages", request), .getMessages(ids: [11, 12, 13]))
    }

    func testDecodesChannelsGetMessages() {
        let request = Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: 301, accessHash: 1)), id: [.inputMessageID(.init(id: 5)), .inputMessageID(.init(id: 6))])
        XCTAssertEqual(self.decode("channels.getMessages", request), .channelsGetMessages(channelId: 301, ids: [5, 6]))
    }

    func testDecodesGetDialogsWithAndWithoutFolder() {
        XCTAssertEqual(self.decode("messages.getDialogs", Api.functions.messages.getDialogs(flags: 0, folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: .inputPeerEmpty, limit: 100, hash: 0)), .getDialogs(folderId: nil, offsetDate: 0, offsetId: 0, offsetPeer: nil, limit: 100))
        XCTAssertEqual(self.decode("messages.getDialogs", Api.functions.messages.getDialogs(flags: (1 << 0) | (1 << 1), folderId: 1, offsetDate: 900, offsetId: 44, offsetPeer: .inputPeerUser(.init(userId: 201, accessHash: 1)), limit: 20, hash: 0)), .getDialogs(folderId: 1, offsetDate: 900, offsetId: 44, offsetPeer: .user(201), limit: 20))
    }

    func testDecodesGetPinnedAndPeerDialogs() {
        XCTAssertEqual(self.decode("messages.getPinnedDialogs", Api.functions.messages.getPinnedDialogs(folderId: 0)), .getPinnedDialogs(folderId: 0))
        let peerDialogs = Api.functions.messages.getPeerDialogs(peers: [.inputDialogPeer(.init(peer: .inputPeerUser(.init(userId: 201, accessHash: 1)))), .inputDialogPeer(.init(peer: .inputPeerChannel(.init(channelId: 302, accessHash: 1))))])
        XCTAssertEqual(self.decode("messages.getPeerDialogs", peerDialogs), .getPeerDialogs(peers: [.user(201), .channel(302)]))
    }

    /// M5c: the topic lists' requests, and the account's own user as its chat (the saved messages' history).
    func testDecodesTopicListRequests() {
        let forum: Api.InputPeer = .inputPeerChannel(.init(channelId: 305, accessHash: 1))
        XCTAssertEqual(self.decode("messages.getForumTopics", Api.functions.messages.getForumTopics(flags: 0, peer: forum, q: nil, iconEmojiId: nil, closed: nil, offsetDate: 900, offsetId: 7, offsetTopic: 3, limit: 100)), .getForumTopics(peer: .channel(305), offsetDate: 900, offsetId: 7, offsetTopic: 3, limit: 100))
        XCTAssertEqual(self.decode("messages.getForumTopicsByID", Api.functions.messages.getForumTopicsByID(peer: forum, topics: [1, 4])), .getForumTopicsByID(peer: .channel(305), topics: [1, 4]))
        XCTAssertEqual(self.decode("messages.getSavedDialogs", Api.functions.messages.getSavedDialogs(flags: 0, parentPeer: nil, offsetDate: 900, offsetId: 25, offsetPeer: .inputPeerEmpty, limit: 100, hash: 0)), .getSavedDialogs(parentPeer: nil, offsetDate: 900, offsetId: 25, offsetPeer: nil, limit: 100))
        XCTAssertEqual(self.decode("messages.getSavedDialogsByID", Api.functions.messages.getSavedDialogsByID(flags: 1 << 1, parentPeer: forum, ids: [.inputPeerUser(.init(userId: 201, accessHash: 1))])), .getSavedDialogsByID(parentPeer: .channel(305), ids: [.user(201)]))
        XCTAssertEqual(self.decode("messages.getHistory", Api.functions.messages.getHistory(peer: .inputPeerUser(.init(userId: TruthWorld.accountId, accessHash: 1)), offsetId: 0, offsetDate: 0, addOffset: 0, limit: 10, maxId: 0, minId: 0, hash: 0)), .getHistory(peer: .selfUser, offsetId: 0, addOffset: 0, limit: 10, maxId: 0, minId: 0))
    }

    /// Stories (decision 5 of the truth-server plan): the stories' requests.
    func testDecodesStoryRequests() {
        let user: Api.InputPeer = .inputPeerUser(.init(userId: 201, accessHash: 1))
        XCTAssertEqual(self.decode("stories.getStoriesByID", Api.functions.stories.getStoriesByID(peer: user, id: [3, 1])), .getStoriesByID(peer: .user(201), ids: [3, 1]))
        XCTAssertEqual(self.decode("stories.getPeerStories", Api.functions.stories.getPeerStories(peer: user)), .getPeerStories(peer: .user(201)))
        XCTAssertEqual(self.decode("stories.getPeerMaxIDs", Api.functions.stories.getPeerMaxIDs(id: [user, .inputPeerUser(.init(userId: 202, accessHash: 1))])), .getPeerMaxIDs(peers: [.user(201), .user(202)]))
    }

    /// M6b: the outbox's requests.
    func testDecodesOutboxRequests() {
        let user: Api.InputPeer = .inputPeerUser(.init(userId: 201, accessHash: 1))
        XCTAssertEqual(self.decode("messages.reorderPinnedDialogs", Api.functions.messages.reorderPinnedDialogs(flags: 1 << 0, folderId: 0, order: [.inputDialogPeer(.init(peer: user)), .inputDialogPeerFolder(.init(folderId: 1)), .inputDialogPeer(.init(peer: .inputPeerChat(.init(chatId: 801))))])), .reorderPinnedDialogs(folderId: 0, order: [.user(201), .chat(801)]))
        XCTAssertEqual(self.decode("folders.editPeerFolders", Api.functions.folders.editPeerFolders(folderPeers: [.inputFolderPeer(.init(peer: user, folderId: 1))])), .editPeerFolders(peers: [TruthFolderPeer(peer: .user(201), folderId: 1)]))
        XCTAssertEqual(self.decode("messages.saveDraft", Api.functions.messages.saveDraft(flags: 0, replyTo: nil, peer: user, message: "a draft, with a longer text than four bytes", entities: [], media: nil, effect: nil, suggestedPost: nil, richMessage: nil)), .saveDraft(peer: .user(201), text: "a draft, with a longer text than four bytes"))
        XCTAssertEqual(self.decode("messages.saveDraft", Api.functions.messages.saveDraft(flags: 0, replyTo: nil, peer: user, message: "", entities: [], media: nil, effect: nil, suggestedPost: nil, richMessage: nil)), .saveDraft(peer: .user(201), text: ""))
        XCTAssertEqual(self.decode("messages.deleteMessages", Api.functions.messages.deleteMessages(flags: 1 << 0, id: [4, 9])), .deleteMessages(ids: [4, 9], revoke: true))
        XCTAssertEqual(self.decode("channels.deleteMessages", Api.functions.channels.deleteMessages(channel: .inputChannel(.init(channelId: 302, accessHash: 1)), id: [7])), .channelsDeleteMessages(channelId: 302, ids: [7]))
        XCTAssertEqual(self.decode("messages.deleteHistory", Api.functions.messages.deleteHistory(flags: 1 << 0, peer: user, maxId: 12, minDate: nil, maxDate: nil)), .deleteHistory(peer: .user(201), maxId: 12, justClear: true, revoke: false))
    }

    /// Chat folders (decision 4 of the truth-server plan): the folders' requests; a folder set decodes as the server keeps
    /// it (its title's text, chats, flags), a deleted one as nil.
    func testDecodesChatFolderRequests() {
        let user: Api.InputPeer = .inputPeerUser(.init(userId: 201, accessHash: 1))
        let group: Api.InputPeer = .inputPeerChat(.init(chatId: 801))
        let channel: Api.InputPeer = .inputPeerChannel(.init(channelId: 301, accessHash: 1))
        let filter: Api.DialogFilter = .dialogFilter(.init(flags: (1 << 2) | (1 << 11) | (1 << 25), id: 7, title: .textWithEntities(.init(text: "Work", entities: [])), emoticon: "x", color: nil, pinnedPeers: [group], includePeers: [user], excludePeers: [channel]))
        XCTAssertEqual(self.decode("messages.updateDialogFilter", Api.functions.messages.updateDialogFilter(flags: 1 << 0, id: 7, filter: filter)), .updateDialogFilter(id: 7, folder: TruthChatFolder(id: 7, title: "Work", included: [.user(201)], excluded: [.channel(301)], pinned: [.chat(801)], flags: (1 << 2) | (1 << 11))))
        XCTAssertEqual(self.decode("messages.updateDialogFilter", Api.functions.messages.updateDialogFilter(flags: 0, id: 7, filter: nil)), .updateDialogFilter(id: 7, folder: nil))
        XCTAssertEqual(self.decode("messages.updateDialogFiltersOrder", Api.functions.messages.updateDialogFiltersOrder(order: [3, 2])), .updateDialogFiltersOrder(order: [3, 2]))
        XCTAssertEqual(self.decode("messages.getDialogFilters", Api.functions.messages.getDialogFilters()), .getDialogFilters)
        XCTAssertEqual(self.decode("messages.getSuggestedDialogFilters", Api.functions.messages.getSuggestedDialogFilters()), .getSuggestedDialogFilters)
    }

    /// Stickers and custom emoji (decision 6 of the truth-server plan): the installed sets' requests, sets by id.
    func testDecodesStickerRequests() {
        let set: Api.InputStickerSet = .inputStickerSetID(.init(id: 7001, accessHash: 1))
        XCTAssertEqual(self.decode("messages.getAllStickers", Api.functions.messages.getAllStickers(hash: 5)), .getAllStickers)
        XCTAssertEqual(self.decode("messages.getEmojiStickers", Api.functions.messages.getEmojiStickers(hash: 0)), .getEmojiStickers)
        XCTAssertEqual(self.decode("messages.getMaskStickers", Api.functions.messages.getMaskStickers(hash: 0)), .getMaskStickers)
        XCTAssertEqual(self.decode("messages.getStickerSet", Api.functions.messages.getStickerSet(stickerset: set, hash: 0)), .getStickerSet(id: 7001))
        XCTAssertEqual(self.decode("messages.installStickerSet", Api.functions.messages.installStickerSet(stickerset: set, archived: .boolTrue)), .installStickerSet(id: 7001, archived: true))
        XCTAssertEqual(self.decode("messages.uninstallStickerSet", Api.functions.messages.uninstallStickerSet(stickerset: set)), .uninstallStickerSet(id: 7001))
        XCTAssertEqual(self.decode("messages.toggleStickerSets", Api.functions.messages.toggleStickerSets(flags: 1 << 1, stickersets: [set])), .toggleStickerSets(ids: [7001], uninstall: false, archive: true, unarchive: false))
        XCTAssertEqual(self.decode("messages.reorderStickerSets", Api.functions.messages.reorderStickerSets(flags: 1 << 1, order: [7102, 7101])), .reorderStickerSets(masks: false, emoji: true, order: [7102, 7101]))
        XCTAssertEqual(self.decode("messages.getCustomEmojiDocuments", Api.functions.messages.getCustomEmojiDocuments(documentId: [710101])), .getCustomEmojiDocuments(ids: [710101]))
    }

    func testUnknownNameIsOther() {
        XCTAssertEqual(decodeTruthRequest(name: "help.getConfig", payload: Data([1, 2, 3, 4])), .other(name: "help.getConfig"))
        XCTAssertEqual(self.decode("updates.getState", Api.functions.updates.getState()), .getState)
    }
}
