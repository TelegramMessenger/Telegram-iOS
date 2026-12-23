import Foundation
import XCTest
import TelegramApi

/// A chat as the truth server names it. `selfUser` is `inputPeerSelf`, the account's own chat (Saved Messages).
enum TruthPeer: Hashable, CustomStringConvertible {
    case user(Int64)
    case chat(Int64)
    case channel(Int64)
    case selfUser

    var description: String {
        switch self {
        case let .user(id):
            return "user\(id)"
        case let .chat(id):
            return "chat\(id)"
        case let .channel(id):
            return "channel\(id)"
        case .selfUser:
            return "self"
        }
    }
}

/// A request state sync sends, with the arguments the truth server answers from, decoded from the bytes
/// `ScriptedServer` records (`ScriptedRequest.payload`, the boxed function). Layouts are `swift_scheme.tl`'s.
enum TruthRequest: Equatable {
    case getState
    case getDifference(pts: Int32, ptsLimit: Int32?, ptsTotalLimit: Int32?, date: Int32, qts: Int32)
    case getChannelDifference(channelId: Int64, pts: Int32, limit: Int32)
    case getHistory(peer: TruthPeer, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32)
    /// A comment thread's page (M5b), `getHistory`'s bounds over the thread's replies.
    case getReplies(peer: TruthPeer, msgId: Int32, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32)
    /// `messages.search` with `inputMessagesFilterPinned` and no query (M5b): the pinned list's page, in a thread when
    /// `topMsgId` is set.
    case searchPinned(peer: TruthPeer, topMsgId: Int32?, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32)
    case getMessages(ids: [Int32])
    case channelsGetMessages(channelId: Int64, ids: [Int32])
    /// `getMessages` with `inputMessageReplyTo` (reply targets): the messages the given ones reply to.
    case getMessagesReplyTo(ids: [Int32])
    case channelsGetMessagesReplyTo(channelId: Int64, ids: [Int32])
    case getDialogs(folderId: Int32?, offsetDate: Int32, offsetId: Int32, offsetPeer: TruthPeer?, limit: Int32)
    case getPinnedDialogs(folderId: Int32)
    /// `inputDialogPeerFolder` entries are left out: the truth server keeps no folders.
    case getPeerDialogs(peers: [TruthPeer])
    /// A forum's topic-list page (M5c), without a query or filter; `getForumTopics` with one is not one the truth
    /// server answers.
    case getForumTopics(peer: TruthPeer, offsetDate: Int32, offsetId: Int32, offsetTopic: Int32, limit: Int32)
    case getForumTopicsByID(peer: TruthPeer, topics: [Int32])
    /// The saved dialogs' page (M5c): the account's without `parentPeer`, a monoforum's with it.
    case getSavedDialogs(parentPeer: TruthPeer?, offsetDate: Int32, offsetId: Int32, offsetPeer: TruthPeer?, limit: Int32)
    case getSavedDialogsByID(parentPeer: TruthPeer?, ids: [TruthPeer])
    /// Reads (M6a): `messages.readHistory`, `channels.readHistory`, `messages.markDialogUnread` (a monoforum's
    /// `parent_peer` and a folder are left out: the peer is nil), `messages.readDiscussion`.
    case readHistory(peer: TruthPeer, maxId: Int32)
    case channelsReadHistory(channelId: Int64, maxId: Int32)
    case markDialogUnread(peer: TruthPeer?, unread: Bool)
    case readDiscussion(peer: TruthPeer, msgId: Int32, readMaxId: Int32)
    /// The outbox (M6b): `messages.reorderPinnedDialogs` (the order's peers; a folder or community in it is left out),
    /// `folders.editPeerFolders`, `messages.saveDraft` of a plain-text draft of a chat (an empty text clears it; a reply,
    /// a thread, entities, media or rich content do not decode), `messages.deleteMessages`, `channels.deleteMessages`,
    /// `messages.deleteHistory` (without dates).
    case reorderPinnedDialogs(folderId: Int32, order: [TruthPeer])
    /// Pinned saved chats (decision 7): `messages.getPinnedSavedDialogs`, `messages.toggleSavedDialogPin` (the dialog's
    /// peer, pinned or not) and `messages.reorderPinnedSavedDialogs` (the order's peers).
    case getPinnedSavedDialogs
    case toggleSavedDialogPin(peer: TruthPeer?, pinned: Bool)
    case reorderPinnedSavedDialogs(order: [TruthPeer])
    case editPeerFolders(peers: [TruthFolderPeer])
    case saveDraft(peer: TruthPeer, text: String)
    case deleteMessages(ids: [Int32], revoke: Bool)
    case channelsDeleteMessages(channelId: Int64, ids: [Int32])
    case deleteHistory(peer: TruthPeer, maxId: Int32, justClear: Bool, revoke: Bool)
    /// Chat folders (decision 4): `messages.getDialogFilters`, `messages.updateDialogFilter` (a folder set, or deleted
    /// with no filter; only a `dialogFilter` decodes, as the sessions make no shared folder), `updateDialogFiltersOrder`,
    /// `getSuggestedDialogFilters`.
    case getDialogFilters
    case updateDialogFilter(id: Int32, folder: TruthChatFolder?)
    case updateDialogFiltersOrder(order: [Int32])
    case getSuggestedDialogFilters
    /// Stickers and custom emoji (decision 6): the installed sets (`messages.getAllStickers`, `getEmojiStickers`,
    /// `getMaskStickers`), a set (`getStickerSet`, by id), installing (`installStickerSet`), uninstalling
    /// (`uninstallStickerSet`), several uninstalled, archived or unarchived at once (`toggleStickerSets`), the order
    /// (`reorderStickerSets`), custom emoji documents (`getCustomEmojiDocuments`).
    case getAllStickers
    case getEmojiStickers
    case getMaskStickers
    case getStickerSet(id: Int64)
    case installStickerSet(id: Int64, archived: Bool)
    case uninstallStickerSet(id: Int64)
    case toggleStickerSets(ids: [Int64], uninstall: Bool, archive: Bool, unarchive: Bool)
    case reorderStickerSets(masks: Bool, emoji: Bool, order: [Int64])
    case getCustomEmojiDocuments(ids: [Int64])
    /// Stories (decision 5): stories by id (`stories.getStoriesByID`), a peer's live stories (`getPeerStories`), and peers'
    /// newest story ids (`getPeerMaxIDs`).
    case getStoriesByID(peer: TruthPeer, ids: [Int32])
    case getPeerStories(peer: TruthPeer)
    case getPeerMaxIDs(peers: [TruthPeer])
    /// Unread counters read here (plan 2b): `messages.readMessageContents` (ids of the account's pts),
    /// `channels.readMessageContents`, and the read-alls `messages.readMentions`, `readReactions` (a saved peer is left
    /// out), `readPollVotes`, of a chat or a forum topic.
    case readMessageContents(ids: [Int32])
    case channelsReadMessageContents(channelId: Int64, ids: [Int32])
    case readMentions(peer: TruthPeer, topMsgId: Int32?)
    case readReactions(peer: TruthPeer, topMsgId: Int32?)
    case readPollVotes(peer: TruthPeer, topMsgId: Int32?)
    /// Unread counters' fills (plan 3): `messages.getUnreadMentions`, `getUnreadReactions` (a saved peer is left out),
    /// `getUnreadPollVotes`, of a chat or a forum topic, paged as `getHistory`.
    case getUnread(kind: TruthCounterKind, peer: TruthPeer, topMsgId: Int32?, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32)
    /// The refresh machine's entries (launch sync time, Part 4a), each with the hash it asked with:
    /// `messages.getAvailableReactions`, `messages.getAttachMenuBots`, `help.getAppConfig`, and `contacts.getTopPeers`
    /// (its categories' flags; the app asks the inline bots').
    case getAvailableReactions(hash: Int32)
    case getAttachMenuBots(hash: Int64)
    case getAppConfig(hash: Int32)
    case getTopPeers(flags: Int32, hash: Int64)
    case other(name: String)
}

/// One `inputFolderPeer` of `folders.editPeerFolders` (M6b): the chat and the folder it goes to (1 the archive, 0 the
/// root list).
struct TruthFolderPeer: Equatable {
    let peer: TruthPeer
    let folderId: Int32
}

private enum TruthTL {
    static let vector = Int32(bitPattern: 0x1cb5c415)

    static let getState = Int32(bitPattern: 0xedd4882a)
    static let getDifference = Int32(bitPattern: 0x19c2f763)
    static let getChannelDifference = Int32(bitPattern: 0x03173d78)
    static let getHistory = Int32(bitPattern: 0x4423e6c5)
    static let getReplies = Int32(bitPattern: 0x22ddd30c)
    static let search = Int32(bitPattern: 0x29ee847a)
    static let inputMessagesFilterPinned = Int32(bitPattern: 0x1bb00451)
    static let getMessages = Int32(bitPattern: 0x63c66506)
    static let channelsGetMessages = Int32(bitPattern: 0xad8c9a23)
    static let getDialogs = Int32(bitPattern: 0xa0f4cb4f)
    static let getPinnedDialogs = Int32(bitPattern: 0xd6b94df2)
    static let getPeerDialogs = Int32(bitPattern: 0xe470bcfd)
    static let getForumTopics = Int32(bitPattern: 0xc68c219a)
    static let getForumTopicsByID = Int32(bitPattern: 0xaf0a4a08)
    static let getSavedDialogs = Int32(bitPattern: 0x1e91fc99)
    static let getSavedDialogsByID = Int32(bitPattern: 0x6f6f9c96)
    static let readHistory = Int32(bitPattern: 0x0e306d3a)
    static let readMessageContents = Int32(bitPattern: 0x36a73f77)
    static let channelsReadMessageContents = Int32(bitPattern: 0xeab5dc38)
    static let readMentions = Int32(bitPattern: 0x36e5bf4d)
    static let readReactions = Int32(bitPattern: 0x9ec44f93)
    static let readPollVotes = Int32(bitPattern: 0x1720b4d8)
    static let getUnreadMentions = Int32(bitPattern: 0xf107e790)
    static let getUnreadReactions = Int32(bitPattern: 0xbd7f90ac)
    static let getUnreadPollVotes = Int32(bitPattern: 0x43286cf2)
    static let channelsReadHistory = Int32(bitPattern: 0xcc104937)
    static let markDialogUnread = Int32(bitPattern: 0x8c5006f8)
    static let readDiscussion = Int32(bitPattern: 0xf731a9f4)
    static let reorderPinnedDialogs = Int32(bitPattern: 0x3b1adf37)
    static let getPinnedSavedDialogs = Int32(bitPattern: 0xd63d94e0)
    static let toggleSavedDialogPin = Int32(bitPattern: 0xac81bbde)
    static let reorderPinnedSavedDialogs = Int32(bitPattern: 0x8b716587)
    static let editPeerFolders = Int32(bitPattern: 0x6847d0ab)
    static let saveDraft = Int32(bitPattern: 0xad0fa15c)
    static let deleteMessages = Int32(bitPattern: 0xe58e95d2)
    static let channelsDeleteMessages = Int32(bitPattern: 0x84c1fd4e)
    static let deleteHistory = Int32(bitPattern: 0xb08f922a)
    static let inputFolderPeer = Int32(bitPattern: 0xfbd2c296)
    static let getDialogFilters = Int32(bitPattern: 0xefd48c89)
    static let updateDialogFilter = Int32(bitPattern: 0x1ad4a04a)
    static let updateDialogFiltersOrder = Int32(bitPattern: 0xc563c1e4)
    static let getSuggestedDialogFilters = Int32(bitPattern: 0xa29cd42c)
    static let getAvailableReactions = Int32(bitPattern: 0x18dea0ac)
    static let getAttachMenuBots = Int32(bitPattern: 0x16fcc2cb)
    static let getAppConfig = Int32(bitPattern: 0x61e3f854)
    static let getTopPeers = Int32(bitPattern: 0x973478b6)
    static let getAllStickers = Int32(bitPattern: 0xb8a0a1a8)
    static let getEmojiStickers = Int32(bitPattern: 0xfbfca18f)
    static let getMaskStickers = Int32(bitPattern: 0x640f82b8)
    static let getStickerSet = Int32(bitPattern: 0xc8a0ec74)
    static let installStickerSet = Int32(bitPattern: 0xc78fe460)
    static let uninstallStickerSet = Int32(bitPattern: 0xf96e55de)
    static let toggleStickerSets = Int32(bitPattern: 0xb5052fea)
    static let reorderStickerSets = Int32(bitPattern: 0x78337739)
    static let getCustomEmojiDocuments = Int32(bitPattern: 0xd9ab0f54)
    static let getStoriesByID = Int32(bitPattern: 0x5774ca74)
    static let getPeerStories = Int32(bitPattern: 0x2c4ada50)
    static let getPeerMaxIDs = Int32(bitPattern: 0x78499170)
    static let inputStickerSetID = Int32(bitPattern: 0x9de7a269)
    static let boolTrue = Int32(bitPattern: 0x997275b5)
    static let boolFalse = Int32(bitPattern: 0xbc799737)

    static let inputPeerEmpty = Int32(bitPattern: 0x7f3b18ea)
    static let inputPeerSelf = Int32(bitPattern: 0x7da07ec9)
    static let inputPeerChat = Int32(bitPattern: 0x35a95cb9)
    static let inputPeerUser = Int32(bitPattern: 0xdde8a54c)
    static let inputPeerChannel = Int32(bitPattern: 0x27bcbbfc)
    static let inputChannel = Int32(bitPattern: 0xf35aec28)
    static let inputMessageID = Int32(bitPattern: 0xa676a322)
    static let inputMessageReplyTo = Int32(bitPattern: 0xbad88395)
    static let inputDialogPeer = Int32(bitPattern: 0xfcaafeb7)
    static let inputDialogPeerFolder = Int32(bitPattern: 0x64600527)
    static let channelMessagesFilterEmpty = Int32(bitPattern: 0x94d42ee7)
}

private struct TruthDecodeError: Error {
    let what: String
}

/// Reads one boxed function, field by field, and throws on anything it does not expect.
private final class TruthTLReader {
    private let reader: BufferReader
    private let data: Data

    init(_ data: Data) {
        self.data = data
        self.reader = BufferReader(Buffer(data: data))
    }

    /// The boxed object at the reader's position, parsed by TelegramApi's own parser (the rest of the bytes).
    func object(_ what: String) throws -> Any {
        let rest = self.data.subdata(in: Int(self.reader.offset) ..< self.data.count)
        guard let object = Api.parse(Buffer(data: rest)) else {
            throw TruthDecodeError(what: what)
        }
        return object
    }

    func int32(_ what: String) throws -> Int32 {
        guard let value = self.reader.readInt32() else {
            throw TruthDecodeError(what: what)
        }
        return value
    }

    func int64(_ what: String) throws -> Int64 {
        guard let value = self.reader.readInt64() else {
            throw TruthDecodeError(what: what)
        }
        return value
    }

    /// Skips a TL `string`: a length byte (or 254 and three length bytes), the bytes, padding to 4.
    func skipString(_ what: String) throws {
        guard let first = self.reader.readBytesAsInt32(1) else {
            throw TruthDecodeError(what: what)
        }
        var length = Int(first)
        var header = 1
        if first == 254 {
            guard let long = self.reader.readBytesAsInt32(3) else {
                throw TruthDecodeError(what: what)
            }
            length = Int(long)
            header = 4
        }
        let total = header + length
        self.reader.skip(length + (4 - total % 4) % 4)
    }

    /// A TL `string` as UTF-8: a length byte (or 254 and three length bytes), the bytes, padding to 4.
    func string(_ what: String) throws -> String {
        guard let first = self.reader.readBytesAsInt32(1) else {
            throw TruthDecodeError(what: what)
        }
        var length = Int(first)
        var header = 1
        if first == 254 {
            guard let long = self.reader.readBytesAsInt32(3) else {
                throw TruthDecodeError(what: what)
            }
            length = Int(long)
            header = 4
        }
        guard let bytes = self.reader.readBuffer(length), let value = String(data: bytes.makeData(), encoding: .utf8) else {
            throw TruthDecodeError(what: what)
        }
        let total = header + length
        self.reader.skip((4 - total % 4) % 4)
        return value
    }

    /// An `InputDialogPeer`: its peer, nil for a folder (`inputDialogPeerFolder`).
    func inputDialogPeer() throws -> TruthPeer? {
        let constructor = try self.int32("InputDialogPeer")
        switch constructor {
        case TruthTL.inputDialogPeer:
            return try self.inputPeer()
        case TruthTL.inputDialogPeerFolder:
            let _ = try self.int32("folder_id")
            return nil
        default:
            throw TruthDecodeError(what: "InputDialogPeer \(String(UInt32(bitPattern: constructor), radix: 16))")
        }
    }

    /// An `InputStickerSet` (decision 6): only `inputStickerSetID` decodes, as the app names installed sets by id.
    func inputStickerSetID() throws -> Int64 {
        let constructor = try self.int32("InputStickerSet")
        guard constructor == TruthTL.inputStickerSetID else {
            throw TruthDecodeError(what: "InputStickerSet \(String(UInt32(bitPattern: constructor), radix: 16))")
        }
        let id = try self.int64("id")
        let _ = try self.int64("access_hash")
        return id
    }

    func bool(_ what: String) throws -> Bool {
        switch try self.int32(what) {
        case TruthTL.boolTrue:
            return true
        case TruthTL.boolFalse:
            return false
        default:
            throw TruthDecodeError(what: "\(what) Bool")
        }
    }

    func vector<T>(_ what: String, _ item: () throws -> T?) throws -> [T] {
        guard try self.int32("\(what) vector") == TruthTL.vector else {
            throw TruthDecodeError(what: "\(what) vector constructor")
        }
        let count = try self.int32("\(what) count")
        var result: [T] = []
        for _ in 0 ..< Int(count) {
            if let value = try item() {
                result.append(value)
            }
        }
        return result
    }

    /// `inputPeerEmpty` is nil.
    func inputPeer() throws -> TruthPeer? {
        let constructor = try self.int32("InputPeer")
        switch constructor {
        case TruthTL.inputPeerEmpty:
            return nil
        case TruthTL.inputPeerSelf:
            return .selfUser
        case TruthTL.inputPeerChat:
            return .chat(try self.int64("chat_id"))
        case TruthTL.inputPeerUser:
            let userId = try self.int64("user_id")
            let _ = try self.int64("access_hash")
            // The account's own user is its own chat, as the server takes it (the saved messages, M5c).
            return userId == TruthWorld.accountId ? .selfUser : .user(userId)
        case TruthTL.inputPeerChannel:
            let channelId = try self.int64("channel_id")
            let _ = try self.int64("access_hash")
            return .channel(channelId)
        default:
            throw TruthDecodeError(what: "InputPeer \(String(UInt32(bitPattern: constructor), radix: 16))")
        }
    }

    func inputChannelId() throws -> Int64 {
        guard try self.int32("InputChannel") == TruthTL.inputChannel else {
            throw TruthDecodeError(what: "InputChannel constructor")
        }
        let channelId = try self.int64("channel_id")
        let _ = try self.int64("access_hash")
        return channelId
    }

    /// An `InputMessage`: its id, and whether it names the message that one replies to (`inputMessageReplyTo`).
    func inputMessage() throws -> (id: Int32, replyTo: Bool) {
        let constructor = try self.int32("InputMessage")
        switch constructor {
        case TruthTL.inputMessageID:
            return (try self.int32("id"), false)
        case TruthTL.inputMessageReplyTo:
            return (try self.int32("id"), true)
        default:
            throw TruthDecodeError(what: "InputMessage \(String(UInt32(bitPattern: constructor), radix: 16))")
        }
    }
}

private func decodeTruthRequestOrThrow(_ payload: Data) throws -> TruthRequest? {
    let reader = TruthTLReader(payload)
    let constructor = try reader.int32("constructor")
    switch constructor {
    case TruthTL.getState:
        return .getState
    case TruthTL.getDifference:
        let flags = try reader.int32("flags")
        let pts = try reader.int32("pts")
        let ptsLimit: Int32? = try (flags & (1 << 1)) != 0 ? reader.int32("pts_limit") : nil
        let ptsTotalLimit: Int32? = try (flags & (1 << 0)) != 0 ? reader.int32("pts_total_limit") : nil
        let date = try reader.int32("date")
        let qts = try reader.int32("qts")
        return .getDifference(pts: pts, ptsLimit: ptsLimit, ptsTotalLimit: ptsTotalLimit, date: date, qts: qts)
    case TruthTL.getChannelDifference:
        let _ = try reader.int32("flags")
        let channelId = try reader.inputChannelId()
        guard try reader.int32("filter") == TruthTL.channelMessagesFilterEmpty else {
            throw TruthDecodeError(what: "a channel difference filter other than channelMessagesFilterEmpty")
        }
        let pts = try reader.int32("pts")
        let limit = try reader.int32("limit")
        return .getChannelDifference(channelId: channelId, pts: pts, limit: limit)
    case TruthTL.getHistory:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getHistory of inputPeerEmpty")
        }
        let offsetId = try reader.int32("offset_id")
        let _ = try reader.int32("offset_date")
        let addOffset = try reader.int32("add_offset")
        let limit = try reader.int32("limit")
        let maxId = try reader.int32("max_id")
        let minId = try reader.int32("min_id")
        let _ = try reader.int64("hash")
        return .getHistory(peer: peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId)
    case TruthTL.getReplies:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getReplies of inputPeerEmpty")
        }
        let msgId = try reader.int32("msg_id")
        let offsetId = try reader.int32("offset_id")
        let _ = try reader.int32("offset_date")
        let addOffset = try reader.int32("add_offset")
        let limit = try reader.int32("limit")
        let maxId = try reader.int32("max_id")
        let minId = try reader.int32("min_id")
        let _ = try reader.int64("hash")
        return .getReplies(peer: peer, msgId: msgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId)
    case TruthTL.search:
        let flags = try reader.int32("flags")
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "search of inputPeerEmpty")
        }
        try reader.skipString("q")
        if flags & ((1 << 0) | (1 << 2) | (1 << 3)) != 0 {
            // A search by author, saved peer or reaction: not one the truth server answers.
            return nil
        }
        let topMsgId: Int32? = try (flags & (1 << 1)) != 0 ? reader.int32("top_msg_id") : nil
        guard try reader.int32("filter") == TruthTL.inputMessagesFilterPinned else {
            return nil
        }
        let _ = try reader.int32("min_date")
        let _ = try reader.int32("max_date")
        let offsetId = try reader.int32("offset_id")
        let addOffset = try reader.int32("add_offset")
        let limit = try reader.int32("limit")
        let maxId = try reader.int32("max_id")
        let minId = try reader.int32("min_id")
        let _ = try reader.int64("hash")
        return .searchPinned(peer: peer, topMsgId: topMsgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId)
    case TruthTL.getMessages:
        let inputs = try reader.vector("id") { try reader.inputMessage() }
        if !inputs.isEmpty && inputs.allSatisfy({ $0.replyTo }) {
            return .getMessagesReplyTo(ids: inputs.map(\.id))
        }
        return .getMessages(ids: inputs.map(\.id))
    case TruthTL.channelsGetMessages:
        let channelId = try reader.inputChannelId()
        let inputs = try reader.vector("id") { try reader.inputMessage() }
        if !inputs.isEmpty && inputs.allSatisfy({ $0.replyTo }) {
            return .channelsGetMessagesReplyTo(channelId: channelId, ids: inputs.map(\.id))
        }
        return .channelsGetMessages(channelId: channelId, ids: inputs.map(\.id))
    case TruthTL.getDialogs:
        let flags = try reader.int32("flags")
        let folderId: Int32? = try (flags & (1 << 1)) != 0 ? reader.int32("folder_id") : nil
        let offsetDate = try reader.int32("offset_date")
        let offsetId = try reader.int32("offset_id")
        let offsetPeer = try reader.inputPeer()
        let limit = try reader.int32("limit")
        let _ = try reader.int64("hash")
        return .getDialogs(folderId: folderId, offsetDate: offsetDate, offsetId: offsetId, offsetPeer: offsetPeer, limit: limit)
    case TruthTL.getPinnedDialogs:
        return .getPinnedDialogs(folderId: try reader.int32("folder_id"))
    case TruthTL.getPeerDialogs:
        let peers = try reader.vector("peers") { () -> TruthPeer? in
            let constructor = try reader.int32("InputDialogPeer")
            switch constructor {
            case TruthTL.inputDialogPeer:
                return try reader.inputPeer()
            case TruthTL.inputDialogPeerFolder:
                let _ = try reader.int32("folder_id")
                return nil
            default:
                throw TruthDecodeError(what: "InputDialogPeer \(String(UInt32(bitPattern: constructor), radix: 16))")
            }
        }
        return .getPeerDialogs(peers: peers)
    case TruthTL.getForumTopics:
        let flags = try reader.int32("flags")
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getForumTopics of inputPeerEmpty")
        }
        if flags & ((1 << 0) | (1 << 1) | (1 << 2)) != 0 {
            // A search or an icon / closed filter of the topics: not one the truth server answers.
            return nil
        }
        let offsetDate = try reader.int32("offset_date")
        let offsetId = try reader.int32("offset_id")
        let offsetTopic = try reader.int32("offset_topic")
        let limit = try reader.int32("limit")
        return .getForumTopics(peer: peer, offsetDate: offsetDate, offsetId: offsetId, offsetTopic: offsetTopic, limit: limit)
    case TruthTL.getForumTopicsByID:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getForumTopicsByID of inputPeerEmpty")
        }
        let topics = try reader.vector("topics") { try reader.int32("topic") }
        return .getForumTopicsByID(peer: peer, topics: topics)
    case TruthTL.getSavedDialogs:
        let flags = try reader.int32("flags")
        let parentPeer: TruthPeer? = try (flags & (1 << 1)) != 0 ? reader.inputPeer() : nil
        let offsetDate = try reader.int32("offset_date")
        let offsetId = try reader.int32("offset_id")
        let offsetPeer = try reader.inputPeer()
        let limit = try reader.int32("limit")
        let _ = try reader.int64("hash")
        return .getSavedDialogs(parentPeer: parentPeer, offsetDate: offsetDate, offsetId: offsetId, offsetPeer: offsetPeer, limit: limit)
    case TruthTL.getSavedDialogsByID:
        let flags = try reader.int32("flags")
        let parentPeer: TruthPeer? = try (flags & (1 << 1)) != 0 ? reader.inputPeer() : nil
        let ids = try reader.vector("ids") { try reader.inputPeer() }
        return .getSavedDialogsByID(parentPeer: parentPeer, ids: ids)
    case TruthTL.readHistory:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "readHistory of inputPeerEmpty")
        }
        return .readHistory(peer: peer, maxId: try reader.int32("max_id"))
    case TruthTL.channelsReadHistory:
        let channelId = try reader.inputChannelId()
        return .channelsReadHistory(channelId: channelId, maxId: try reader.int32("max_id"))
    case TruthTL.readMessageContents:
        return .readMessageContents(ids: try reader.vector("id") { try reader.int32("id") })
    case TruthTL.channelsReadMessageContents:
        let channelId = try reader.inputChannelId()
        return .channelsReadMessageContents(channelId: channelId, ids: try reader.vector("id") { try reader.int32("id") })
    case TruthTL.readMentions, TruthTL.readReactions, TruthTL.readPollVotes:
        let flags = try reader.int32("flags")
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "a read-all of inputPeerEmpty")
        }
        let topMsgId: Int32? = try (flags & (1 << 0)) != 0 ? reader.int32("top_msg_id") : nil
        if constructor == TruthTL.readMentions {
            return .readMentions(peer: peer, topMsgId: topMsgId)
        } else if constructor == TruthTL.readReactions {
            return .readReactions(peer: peer, topMsgId: topMsgId)
        } else {
            return .readPollVotes(peer: peer, topMsgId: topMsgId)
        }
    case TruthTL.getUnreadMentions, TruthTL.getUnreadReactions, TruthTL.getUnreadPollVotes:
        let flags = try reader.int32("flags")
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "an unread page of inputPeerEmpty")
        }
        let topMsgId: Int32? = try (flags & (1 << 0)) != 0 ? reader.int32("top_msg_id") : nil
        if constructor == TruthTL.getUnreadReactions && (flags & (1 << 1)) != 0 {
            let _ = try reader.inputPeer()
        }
        let offsetId = try reader.int32("offset_id")
        let addOffset = try reader.int32("add_offset")
        let limit = try reader.int32("limit")
        let maxId = try reader.int32("max_id")
        let minId = try reader.int32("min_id")
        let kind: TruthCounterKind = constructor == TruthTL.getUnreadMentions ? .mention : (constructor == TruthTL.getUnreadReactions ? .reaction : .pollVote)
        return .getUnread(kind: kind, peer: peer, topMsgId: topMsgId, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId)
    case TruthTL.markDialogUnread:
        let flags = try reader.int32("flags")
        let parentPeer: TruthPeer? = try (flags & (1 << 1)) != 0 ? reader.inputPeer() : nil
        var peer: TruthPeer?
        let constructor = try reader.int32("InputDialogPeer")
        switch constructor {
        case TruthTL.inputDialogPeer:
            peer = try reader.inputPeer()
        case TruthTL.inputDialogPeerFolder:
            let _ = try reader.int32("folder_id")
        default:
            throw TruthDecodeError(what: "InputDialogPeer \(String(UInt32(bitPattern: constructor), radix: 16))")
        }
        return .markDialogUnread(peer: parentPeer == nil ? peer : nil, unread: (flags & (1 << 0)) != 0)
    case TruthTL.readDiscussion:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "readDiscussion of inputPeerEmpty")
        }
        let msgId = try reader.int32("msg_id")
        return .readDiscussion(peer: peer, msgId: msgId, readMaxId: try reader.int32("read_max_id"))
    case TruthTL.reorderPinnedDialogs:
        let _ = try reader.int32("flags")
        let folderId = try reader.int32("folder_id")
        let order = try reader.vector("order") { try reader.inputDialogPeer() }
        return .reorderPinnedDialogs(folderId: folderId, order: order)
    case TruthTL.getPinnedSavedDialogs:
        return .getPinnedSavedDialogs
    case TruthTL.toggleSavedDialogPin:
        let flags = try reader.int32("flags")
        let peer = try reader.inputDialogPeer()
        return .toggleSavedDialogPin(peer: peer, pinned: (flags & (1 << 0)) != 0)
    case TruthTL.reorderPinnedSavedDialogs:
        let _ = try reader.int32("flags")
        let order = try reader.vector("order") { try reader.inputDialogPeer() }
        return .reorderPinnedSavedDialogs(order: order)
    case TruthTL.editPeerFolders:
        let peers = try reader.vector("folder_peers") { () -> TruthFolderPeer? in
            guard try reader.int32("InputFolderPeer") == TruthTL.inputFolderPeer else {
                throw TruthDecodeError(what: "InputFolderPeer constructor")
            }
            guard let peer = try reader.inputPeer() else {
                throw TruthDecodeError(what: "inputFolderPeer of inputPeerEmpty")
            }
            return TruthFolderPeer(peer: peer, folderId: try reader.int32("folder_id"))
        }
        return .editPeerFolders(peers: peers)
    case TruthTL.saveDraft:
        let flags = try reader.int32("flags")
        // reply_to (4), entities (3), media (5), effect (7), suggested_post (8), rich_message (9): not a plain draft.
        let unsupported: Int32 = (1 << 3) | (1 << 4) | (1 << 5) | (1 << 7) | (1 << 8) | (1 << 9)
        if flags & unsupported != 0 {
            throw TruthDecodeError(what: "saveDraft with flags \(flags): only plain-text drafts of a chat decode")
        }
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "saveDraft of inputPeerEmpty")
        }
        return .saveDraft(peer: peer, text: try reader.string("message"))
    case TruthTL.deleteMessages:
        let flags = try reader.int32("flags")
        let ids = try reader.vector("id") { try reader.int32("id") }
        return .deleteMessages(ids: ids, revoke: (flags & (1 << 0)) != 0)
    case TruthTL.channelsDeleteMessages:
        let channelId = try reader.inputChannelId()
        let ids = try reader.vector("id") { try reader.int32("id") }
        return .channelsDeleteMessages(channelId: channelId, ids: ids)
    case TruthTL.deleteHistory:
        let flags = try reader.int32("flags")
        if flags & ((1 << 2) | (1 << 3)) != 0 {
            throw TruthDecodeError(what: "deleteHistory by dates")
        }
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "deleteHistory of inputPeerEmpty")
        }
        return .deleteHistory(peer: peer, maxId: try reader.int32("max_id"), justClear: (flags & (1 << 0)) != 0, revoke: (flags & (1 << 1)) != 0)
    case TruthTL.getDialogFilters:
        return .getDialogFilters
    case TruthTL.getSuggestedDialogFilters:
        return .getSuggestedDialogFilters
    case TruthTL.updateDialogFilter:
        let flags = try reader.int32("flags")
        let id = try reader.int32("id")
        guard flags & (1 << 0) != 0 else {
            return .updateDialogFilter(id: id, folder: nil)
        }
        guard let filter = try reader.object("filter") as? Api.DialogFilter, let folder = truthChatFolder(filter) else {
            throw TruthDecodeError(what: "updateDialogFilter with a filter other than dialogFilter")
        }
        return .updateDialogFilter(id: id, folder: folder)
    case TruthTL.updateDialogFiltersOrder:
        return .updateDialogFiltersOrder(order: try reader.vector("order") { try reader.int32("id") })
    case TruthTL.getAvailableReactions:
        return .getAvailableReactions(hash: try reader.int32("hash"))
    case TruthTL.getAttachMenuBots:
        return .getAttachMenuBots(hash: try reader.int64("hash"))
    case TruthTL.getAppConfig:
        return .getAppConfig(hash: try reader.int32("hash"))
    case TruthTL.getTopPeers:
        let flags = try reader.int32("flags")
        let _ = try reader.int32("offset")
        let _ = try reader.int32("limit")
        return .getTopPeers(flags: flags, hash: try reader.int64("hash"))
    case TruthTL.getAllStickers:
        let _ = try reader.int64("hash")
        return .getAllStickers
    case TruthTL.getEmojiStickers:
        let _ = try reader.int64("hash")
        return .getEmojiStickers
    case TruthTL.getMaskStickers:
        let _ = try reader.int64("hash")
        return .getMaskStickers
    case TruthTL.getStickerSet:
        let id = try reader.inputStickerSetID()
        let _ = try reader.int32("hash")
        return .getStickerSet(id: id)
    case TruthTL.installStickerSet:
        let id = try reader.inputStickerSetID()
        return .installStickerSet(id: id, archived: try reader.bool("archived"))
    case TruthTL.uninstallStickerSet:
        return .uninstallStickerSet(id: try reader.inputStickerSetID())
    case TruthTL.toggleStickerSets:
        let flags = try reader.int32("flags")
        let ids = try reader.vector("stickersets") { try reader.inputStickerSetID() }
        return .toggleStickerSets(ids: ids, uninstall: flags & (1 << 0) != 0, archive: flags & (1 << 1) != 0, unarchive: flags & (1 << 2) != 0)
    case TruthTL.reorderStickerSets:
        let flags = try reader.int32("flags")
        return .reorderStickerSets(masks: flags & (1 << 0) != 0, emoji: flags & (1 << 1) != 0, order: try reader.vector("order") { try reader.int64("id") })
    case TruthTL.getCustomEmojiDocuments:
        return .getCustomEmojiDocuments(ids: try reader.vector("document_id") { try reader.int64("id") })
    case TruthTL.getStoriesByID:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getStoriesByID of inputPeerEmpty")
        }
        return .getStoriesByID(peer: peer, ids: try reader.vector("id") { try reader.int32("id") })
    case TruthTL.getPeerStories:
        guard let peer = try reader.inputPeer() else {
            throw TruthDecodeError(what: "getPeerStories of inputPeerEmpty")
        }
        return .getPeerStories(peer: peer)
    case TruthTL.getPeerMaxIDs:
        return .getPeerMaxIDs(peers: try reader.vector("id") { try reader.inputPeer() })
    default:
        return nil
    }
}

/// A `dialogFilter` as the truth server keeps it (decision 4): its title's text, its chats and flags (the categories and
/// exclusions; emoticon, colour and title entities are not kept, as the sessions set none). Nil for the default and a
/// shared folder.
func truthChatFolder(_ filter: Api.DialogFilter) -> TruthChatFolder? {
    guard case let .dialogFilter(data) = filter else {
        return nil
    }
    func peers(_ peers: [Api.InputPeer]) -> [TruthPeer] {
        return peers.compactMap { peer -> TruthPeer? in
            switch peer {
            case let .inputPeerUser(user):
                return .user(user.userId)
            case let .inputPeerChat(chat):
                return .chat(chat.chatId)
            case let .inputPeerChannel(channel):
                return .channel(channel.channelId)
            default:
                return nil
            }
        }
    }
    let title: String
    switch data.title {
    case let .textWithEntities(text):
        title = text.text
    }
    let kept: Int32 = 0x1f | (1 << 11) | (1 << 12) | (1 << 13)
    return TruthChatFolder(id: data.id, title: title, included: peers(data.includePeers), excluded: peers(data.excludePeers), pinned: peers(data.pinnedPeers), flags: data.flags & kept)
}

/// The request `payload` carries (`name` is the function's name, `ScriptedRequest.name`). A function the truth server
/// does not know is `.other`; one it knows whose bytes do not decode fails the running test, naming the field.
func decodeTruthRequest(name: String, payload: Data) -> TruthRequest {
    do {
        if let request = try decodeTruthRequestOrThrow(payload) {
            return request
        }
    } catch let error as TruthDecodeError {
        XCTFail("truth server: \(name) does not decode: \(error.what)")
    } catch {
        XCTFail("truth server: \(name) does not decode: \(error)")
    }
    return .other(name: name)
}
