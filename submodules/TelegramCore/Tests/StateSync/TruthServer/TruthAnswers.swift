import Foundation
import TelegramApi
@testable import TelegramCore

/// How much one answer carries.
struct TruthLimits {
    /// Log entries per `getDifference` answer; more makes it a `differenceSlice`.
    var differenceSlice = 20
    /// A channel this many pts behind gets `channelDifferenceTooLong`.
    var channelDifferenceTooLong = 60
    /// Messages a `channelDifferenceTooLong` carries, newest first.
    var channelTooLongMessages = 20
}

// MARK: - Api values for the world

enum TruthApi {
    static func user(_ id: Int64) -> Api.User {
        return StateSyncApi.user(id: id, accessHash: 1, firstName: "U\(id)", isSelf: id == TruthWorld.accountId)
    }

    static func users(_ world: TruthWorld) -> [Api.User] {
        return ([TruthWorld.accountId] + world.users).map { self.user($0) }
    }

    /// `chat#41cbf256` for a basic group the account is in.
    static func basicGroup(_ id: Int64, world: TruthWorld) -> Api.Chat {
        return .chat(.init(flags: 0, id: id, title: "G\(id)", photo: .chatPhotoEmpty, participantsCount: Int32(world.shape.groupMembers.count + 1), date: 1, version: 1, migratedTo: nil, adminRights: nil, defaultBannedRights: nil))
    }

    /// `channel#…` for a megagroup the account is in: `megagroup` flags.8, `access_hash` flags.13.
    static func megagroup(_ id: Int64) -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13)
        return .channel(.init(flags: flags, flags2: 0, id: id, accessHash: 1, title: "M\(id)", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
    }

    /// A forum megagroup (M5c): a megagroup's flags and `forum` flags.30.
    static func forum(_ id: Int64) -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13) | (1 << 30)
        return .channel(.init(flags: flags, flags2: 0, id: id, accessHash: 1, title: "F\(id)", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
    }

    /// A monoforum (decision 8): a megagroup's flags and `monoforum` flags2.17, as its admin sees it.
    static func monoforum(_ id: Int64) -> Api.Chat {
        let flags: Int32 = (1 << 8) | (1 << 13)
        return .channel(.init(flags: flags, flags2: 1 << 17, id: id, accessHash: 1, title: "D\(id)", username: nil, photo: .chatPhotoEmpty, date: 1, restrictionReason: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, participantsCount: nil, usernames: nil, storiesMaxId: nil, color: nil, profileColor: nil, emojiStatus: nil, level: nil, subscriptionUntilDate: nil, botVerificationIcon: nil, sendPaidMessagesStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil, pinnedMsgId: nil))
    }

    /// A live story (decision 5): `storyItem#53a1f8f1`, public, its media unsupported (as `StoryUpdateEventTests`'s). It
    /// expires far in the future: the world's dates are in 2023, and an expiry the app compared with the wall clock would
    /// make a seed depend on the day it runs; the world ends a story itself (`TruthStory.expired`).
    static func storyItem(_ story: TruthStory) -> Api.StoryItem {
        return .storyItem(.init(flags: 1 << 7, id: story.id, date: story.date, fromId: nil, fwdFrom: nil, expireDate: Int32.max - 1, caption: nil, entities: nil, media: .messageMediaUnsupported, mediaAreas: nil, privacy: nil, views: nil, sentReaction: nil, albums: nil, music: nil, sentPaidReactionCount: nil, sentPaidReactionPrivacy: nil))
    }

    static func chats(_ world: TruthWorld) -> [Api.Chat] {
        return world.basicGroups.map { self.basicGroup($0, world: world) } + world.broadcastChannels.map { StateSyncApi.broadcastChannel(id: $0, accessHash: 1, title: "C\($0)") } + world.megagroups.map { self.megagroup($0) } + world.forums.map { self.forum($0) } + world.shape.monoforums.map { self.monoforum($0) }
    }

    /// A monoforum's saved dialog (decision 8), `monoForumDialog#64407ea7`: its top, everything in it read.
    static func monoforumDialog(peer: Int64, top: TruthMessage, in chat: TruthPeer, world: TruthWorld) -> Api.SavedDialog {
        let maxId = world.existing(chat).filter { $0.savedPeer == peer }.last?.id ?? top.id
        return .monoForumDialog(.init(flags: 0, peer: .peerUser(.init(userId: peer)), topMessage: top.id, readInboxMaxId: maxId, readOutboxMaxId: maxId, unreadCount: 0, unreadReactionsCount: 0, draft: nil))
    }

    /// A chat as an input peer (access hash 1, as every world peer has); the account's own chat as `inputPeerSelf`.
    static func inputPeer(_ chat: TruthPeer) -> Api.InputPeer {
        switch chat {
        case let .user(id):
            return .inputPeerUser(.init(userId: id, accessHash: 1))
        case let .chat(id):
            return .inputPeerChat(.init(chatId: id))
        case let .channel(id):
            return .inputPeerChannel(.init(channelId: id, accessHash: 1))
        case .selfUser:
            return .inputPeerSelf
        }
    }

    /// A chat folder (decision 4) as `dialogFilter#aa472651`: its flags, title (no entities), chats.
    /// A catalog set (decision 6), `stickerSet#2dd14edc`: an emoji set's flags.7; two documents, a fixed hash.
    static func stickerSet(_ set: TruthStickerSet) -> Api.StickerSet {
        let flags: Int32 = set.kind == .emoji ? (1 << 7) : 0
        return .stickerSet(.init(flags: flags, installedDate: nil, id: set.id, accessHash: 1, title: "S\(set.id)", shortName: "s\(set.id)", thumbs: nil, thumbDcId: nil, thumbVersion: nil, thumbDocumentId: nil, count: Int32(set.documents.count), hash: set.hash))
    }

    /// A catalog document (decision 6): a sticker's or a custom emoji's, with its set.
    static func stickerDocument(_ id: Int64) -> Api.Document {
        let set = TruthWorld.stickerSet(ofDocument: id)
        let input: Api.InputStickerSet = .inputStickerSetID(.init(id: set?.id ?? 0, accessHash: 1))
        let attribute: Api.DocumentAttribute = set?.kind == .emoji ? .documentAttributeCustomEmoji(.init(flags: 0, alt: "*", stickerset: input)) : .documentAttributeSticker(.init(flags: 0, alt: "*", stickerset: input, maskCoords: nil))
        return .document(.init(flags: 0, id: id, accessHash: 1, fileReference: Buffer(), date: 1, mimeType: "application/x-tgsticker", size: 100, thumbs: nil, videoThumbs: nil, dcId: 1, attributes: [attribute, .documentAttributeFilename(.init(fileName: "sticker.tgs"))]))
    }

    /// A message's custom emoji (decision 6), one entity per character from the first.
    static func customEmojiEntities(_ message: TruthMessage) -> [Api.MessageEntity]? {
        if message.customEmoji.isEmpty {
            return nil
        }
        return message.customEmoji.enumerated().map { index, document in
            return .messageEntityCustomEmoji(.init(offset: Int32(index), length: 1, documentId: document))
        }
    }

    static func dialogFilter(_ folder: TruthChatFolder) -> Api.DialogFilter {
        return .dialogFilter(.init(flags: folder.flags, id: folder.id, title: .textWithEntities(.init(text: folder.title, entities: [])), emoticon: nil, color: nil, pinnedPeers: folder.pinned.map(TruthApi.inputPeer), includePeers: folder.included.map(TruthApi.inputPeer), excludePeers: folder.excluded.map(TruthApi.inputPeer)))
    }

    static func peer(_ chat: TruthPeer) -> Api.Peer {
        switch chat {
        case let .user(id):
            return .peerUser(.init(userId: id))
        case let .chat(id):
            return .peerChat(.init(chatId: id))
        case let .channel(id):
            return .peerChannel(.init(channelId: id))
        case .selfUser:
            return .peerUser(.init(userId: TruthWorld.accountId))
        }
    }

    /// `message#7600b9d3`: `out` flags.1; `from_id` flags.8 on a private chat's incoming message and on every group
    /// and megagroup message; `post` flags.14, and no `from_id`, on a broadcast post; `edit_date` flags.15 on an
    /// edited message. In a forum (M5c) a message in a topic replies to its root with `forum_topic`, and a topic's root
    /// is `messageService` with `messageActionTopicCreate`; a saved message carries `saved_peer_id` flags.28.
    static func message(_ message: TruthMessage) -> Api.Message {
        if message.createsTopic {
            var flags: Int32 = 0
            if message.fromUserId != nil {
                flags |= 1 << 8
            }
            return .messageService(.init(flags: flags, id: message.id, fromId: message.fromUserId.map { .peerUser(.init(userId: $0)) }, peerId: self.peer(message.chat), savedPeerId: nil, replyTo: nil, date: message.date, action: .messageActionTopicCreate(.init(flags: 0, title: "T\(message.id)", iconColor: 0, iconEmojiId: nil)), reactions: nil, ttlPeriod: nil))
        }
        var flags: Int32 = 0
        if message.outgoing {
            flags |= 1 << 1
        }
        var fromId: Api.Peer?
        switch message.chat {
        case .user:
            fromId = message.outgoing ? nil : message.fromUserId.map { .peerUser(.init(userId: $0)) }
        case .chat, .channel:
            fromId = message.fromUserId.map { .peerUser(.init(userId: $0)) }
        case .selfUser:
            fromId = nil
        }
        // A broadcast post is the one channel message without an author (`TruthWorld.receive`).
        if message.chat.isChannel && message.fromUserId == nil {
            flags |= 1 << 14
            fromId = nil
        }
        if fromId != nil {
            flags |= 1 << 8
        }
        if message.editDate != nil {
            flags |= 1 << 15
        }
        if message.replyToTop != nil || message.topic != nil || message.replyStory != nil {
            flags |= 1 << 3
        }
        if message.pinned {
            flags |= 1 << 24
        }
        if message.savedPeer != nil {
            flags |= 1 << 28
        }
        if !message.customEmoji.isEmpty {
            flags |= 1 << 7
        }
        // Unread counters: a mention (`mentioned` flags.4), unseen until read (`media_unread` flags.5); a reaction.
        if message.mentioned {
            flags |= 1 << 4
        }
        if message.mentionUnseen {
            flags |= 1 << 5
        }
        let reactions = self.reactions(message)
        if reactions != nil {
            flags |= 1 << 20
        }
        let replyTo: Api.MessageReplyHeader?
        if let replyStory = message.replyStory {
            // Stories (decision 5): a reply to a story.
            replyTo = .messageReplyStoryHeader(.init(peer: .peerUser(.init(userId: replyStory.peer)), storyId: replyStory.id))
        } else if let topic = message.topic {
            replyTo = .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: topic, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
        } else {
            replyTo = message.replyToTop.map { StateSyncApi.replyHeader(toMessageId: $0) }
        }
        // Stories (decision 5): a story's media carries the story by reference only (no `story` item). Unread counters: a
        // poll of the account's.
        let media: Api.MessageMedia? = message.story.map { .messageMediaStory(.init(flags: 0, peer: .peerUser(.init(userId: $0.peer)), id: $0.id, story: nil)) } ?? (message.poll ? self.pollMedia(message) : nil)
        if media != nil {
            flags |= 1 << 9
        }
        return .message(.init(flags: flags, flags2: 0, id: message.id, fromId: fromId, fromBoostsApplied: nil, fromRank: nil, peerId: self.peer(message.chat), savedPeerId: message.savedPeer.map { .peerUser(.init(userId: $0)) }, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: replyTo, date: message.date, message: message.text, transcriptionTimestamps: nil, media: media, replyMarkup: nil, entities: TruthApi.customEmojiEntities(message), views: nil, forwards: nil, replies: nil, editDate: message.editDate, postAuthor: nil, groupedId: nil, reactions: reactions, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
    }

    /// Unread counters: a reacted message's reactions, one 👍 by its reactor, a recent reaction `unread` (flags.1) until
    /// seen; nil for a message nobody reacted to.
    static func reactions(_ message: TruthMessage) -> Api.MessageReactions? {
        guard let reactor = message.reactor else {
            return nil
        }
        let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "👍"))
        let recent: Api.MessagePeerReaction = .messagePeerReaction(.init(flags: message.reactionUnseen ? (1 << 1) : 0, peerId: .peerUser(.init(userId: reactor)), date: message.date, reaction: reaction))
        return .messageReactions(.init(flags: 1 << 1, results: [.reactionCount(.init(flags: 0, chosenOrder: nil, reaction: reaction, count: 1))], recentReactions: [recent], topReactors: nil))
    }

    /// Unread counters: a poll's id, unique per message.
    static func pollId(_ message: TruthMessage) -> Int64 {
        return message.chat.peerId.toInt64() &* 100_000 &+ Int64(message.id)
    }

    /// Unread counters: a poll's results, `has_unread_votes` (flags.6) while a member's vote is unseen; never `min`.
    static func pollResults(_ message: TruthMessage) -> Api.PollResults {
        return .pollResults(.init(flags: message.pollVotesUnseen ? (1 << 6) : 0, results: nil, totalVoters: nil, recentVoters: nil, solution: nil, solutionEntities: nil, solutionMedia: nil))
    }

    /// Unread counters: an account's poll with no answers, and its results.
    static func pollMedia(_ message: TruthMessage) -> Api.MessageMedia {
        let poll: Api.Poll = .poll(.init(id: self.pollId(message), flags: 0, question: .textWithEntities(.init(text: "poll \(message.id)", entities: [])), answers: [], closePeriod: nil, closeDate: nil, countriesIso2: nil, hash: 0))
        return .messageMediaPoll(.init(flags: 0, poll: poll, results: self.pollResults(message), attachedMedia: nil))
    }

    /// `messageService#7a800e0a` with `messageActionHistoryClear`: a cleared chat's top in the chat list.
    static func historyClear(_ chat: TruthPeer, id: Int32, date: Int32) -> Api.Message {
        return .messageService(.init(flags: 0, id: id, fromId: nil, peerId: self.peer(chat), savedPeerId: nil, replyTo: nil, date: date, action: .messageActionHistoryClear, reactions: nil, ttlPeriod: nil))
    }

    static func messageEmpty(_ id: Int32) -> Api.Message {
        return .messageEmpty(.init(flags: 0, id: id, peerId: nil))
    }

    static func state(_ world: TruthWorld, pts: Int32? = nil) -> Api.updates.State {
        return StateSyncApi.state(pts: pts ?? world.pts, qts: world.qts, date: world.date, seq: world.seq)
    }

    /// `forumTopic#fcdad815` (M5c): `closed` flags.2, `pinned` flags.3, `hidden` flags.6; read up to the highest id it
    /// ever held, nothing unread; made by its author. With read states (M6a) its inbox mark is the account's, the
    /// messages above it unread.
    static func forumTopic(_ forumId: Int64, _ topic: TruthTopic, top: TruthMessage, world: TruthWorld) -> Api.ForumTopic {
        var readInbox = topic.maxId
        var unread: Int32 = 0
        if world.shape.readStates {
            // Not a read the app is told for sure: a history fill stores a topic only when none is stored, a
            // confirmation stores nothing, a page over a moved boundary writes nothing. Only a topic read's push counts.
            readInbox = topic.read
            unread = world.topicUnread(.channel(forumId), topic)
        }
        let counts = world.counterCounts(.channel(forumId), topic: topic.id)
        var flags: Int32 = 0
        if topic.closed {
            flags |= 1 << 2
        }
        if topic.pinned {
            flags |= 1 << 3
        }
        if topic.hidden {
            flags |= 1 << 6
        }
        return .forumTopic(.init(flags: flags, id: topic.id, date: topic.date, peer: .peerChannel(.init(channelId: forumId)), title: topic.title, iconColor: 0, iconEmojiId: nil, topMessage: top.id, readInboxMaxId: readInbox, readOutboxMaxId: topic.maxId, unreadCount: unread, unreadMentionsCount: counts.mentions, unreadReactionsCount: counts.reactions, unreadPollVotesCount: counts.pollVotes, fromId: .peerUser(.init(userId: topic.author)), notifySettings: StateSyncApi.emptyNotifySettings(), draft: nil))
    }

    /// The forum topics `messages` belong to, each once in the order they first appear, those the forum lists: what a
    /// forum's `messages.Messages` answer carries in `topics` (empty for any other chat).
    static func topics(of messages: [TruthMessage], in chat: TruthPeer, world: TruthWorld) -> [Api.ForumTopic] {
        guard world.isForum(chat), case let .channel(forumId) = chat else {
            return []
        }
        var seen = Set<Int32>()
        var result: [Api.ForumTopic] = []
        for message in messages {
            let topic = world.topicId(of: message)
            if seen.insert(topic).inserted, let listed = world.listedTopic(chat, topic) {
                result.append(self.forumTopic(forumId, listed.topic, top: listed.top, world: world))
            }
        }
        return result
    }
}

// MARK: - The chat list

/// A chat's top in the chat list: its newest message, or a cleared chat's service message; nil when it has neither.
private func truthDialogTop(_ chat: TruthPeer, world: TruthWorld) -> (id: Int32, date: Int32, message: Api.Message)? {
    if let newest = world.existing(chat).last {
        return (newest.id, newest.date, TruthApi.message(newest))
    }
    if let cleared = world.clearedTop[chat] {
        return (cleared.id, cleared.date, TruthApi.historyClear(chat, id: cleared.id, date: cleared.date))
    }
    return nil
}

/// The chat's dialog, everything read; a channel's carries its pts, which marks it delivered. A pinned chat's is
/// flagged pinned, an archived chat's names the archive. With read states (M6a) it carries the chat's marks, the
/// messages above the inbox mark unread and `unread_mark` flags.3, and the app is told them.
private func truthDialog(_ chat: TruthPeer, top: Int32, world: TruthWorld) -> Api.Dialog {
    var pts: Int32?
    if case let .channel(channelId) = chat {
        pts = world.channelPts[channelId]
        world.deliveredChannelPts[channelId] = pts
    }
    // Drafts made elsewhere (decision 9): the chat's draft with its date, and the app is told it; none when it has none
    // (as the server sends it: a dialog never clears a draft).
    var draft: Api.DraftMessage?
    if world.shape.drafts, let text = world.drafts[chat], !text.isEmpty {
        draft = truthDraft(text, date: world.draftDates[chat] ?? world.date)
        world.noteDeliveredDraft(chat, text: text)
    }
    if world.shape.readStates || draft != nil {
        let marks = world.shape.readStates ? world.marks(chat) : TruthWorld.ReadMarks(inbox: top, outbox: top, markedUnread: false)
        if world.shape.readStates {
            world.noteDeliveredRead(chat, inbox: marks.inbox, outbox: marks.outbox)
        }
        var flags: Int32 = 0
        if pts != nil {
            flags |= 1 << 0
        }
        if world.pinned.contains(chat) {
            flags |= 1 << 2
        }
        if marks.markedUnread {
            flags |= 1 << 3
        }
        if world.archived.contains(chat) {
            flags |= 1 << 4
        }
        return .dialog(.init(flags: flags, peer: TruthApi.peer(chat), topMessage: top, readInboxMaxId: marks.inbox, readOutboxMaxId: marks.outbox, unreadCount: world.shape.readStates ? world.unreadAbove(chat, marks.inbox) : 0, unreadMentionsCount: world.counterCounts(chat).mentions, unreadReactionsCount: world.counterCounts(chat).reactions, unreadPollVotesCount: world.counterCounts(chat).pollVotes, notifySettings: StateSyncApi.emptyNotifySettings(), pts: pts, draft: draft, folderId: world.archived.contains(chat) ? 1 : nil, ttlPeriod: nil))
    }
    return StateSyncApi.dialog(peer: TruthApi.peer(chat), topMessage: top, readInboxMaxId: top, readOutboxMaxId: top, unreadCount: 0, pts: pts, pinned: world.pinned.contains(chat), folderId: world.archived.contains(chat) ? 1 : nil, unreadMentionsCount: world.counterCounts(chat).mentions, unreadReactionsCount: world.counterCounts(chat).reactions, unreadPollVotesCount: world.counterCounts(chat).pollVotes)
}

/// The dialogs of `chats` that have a top, in order, with their top messages. With `includesTopless` (the pinned chats'
/// answer, `messages.getPinnedDialogs`; owner, 2026-11-03: "Server includes it") a chat with no top is listed too, its
/// top message 0 and no message, as the real server lists a pinned chat with no messages.
private func truthDialogs(_ chats: [TruthPeer], world: TruthWorld, includesTopless: Bool = false) -> (dialogs: [Api.Dialog], messages: [Api.Message]) {
    var dialogs: [Api.Dialog] = []
    var messages: [Api.Message] = []
    for chat in chats {
        // Its dialog tells the app its counts (the judgment before the final confirmation).
        world.noteCounterTold(chat)
        if let top = truthDialogTop(chat, world: world) {
            dialogs.append(truthDialog(chat, top: top.id, world: world))
            messages.append(top.message)
        } else if includesTopless {
            dialogs.append(truthDialog(chat, top: 0, world: world))
        }
    }
    return (dialogs, messages)
}

// MARK: - Answers

/// The error the world answers `request` with instead: CHANNEL_PRIVATE for a channel request (getChannelDifference, a
/// getPeerDialogs of one channel) of a channel the account has left.
func truthError(_ request: TruthRequest, world: TruthWorld) -> (code: Int32, text: String)? {
    switch request {
    case let .getChannelDifference(channelId, _, _) where world.leftChannels.contains(channelId):
        return (400, "CHANNEL_PRIVATE")
    case let .getPeerDialogs(peers):
        if peers.count == 1, case let .channel(channelId) = peers[0], world.leftChannels.contains(channelId) {
            return (400, "CHANNEL_PRIVATE")
        }
        return nil
    case let .getSavedDialogs(parentPeer?, _, _, _, _), let .getSavedDialogsByID(parentPeer?, _):
        // A parent peer that is no monoforum of the world (decision 8): a definite error, so a list the world cannot
        // give fails instead of hanging silently.
        return world.isMonoforum(parentPeer) ? nil : (400, "PARENT_PEER_INVALID")
    case let .getStickerSet(id), let .installStickerSet(id, _), let .uninstallStickerSet(id):
        // Stickers (decision 6): a set the catalog does not have.
        return TruthWorld.stickerSet(id) == nil ? (400, "STICKERSET_INVALID") : nil
    default:
        return nil
    }
}

/// The world's answer to `request`, of exactly the function's result type, or nil when the truth server does not
/// answer it. Answering reads the world and marks the channel pts it hands out as delivered.
func truthAnswer(_ request: TruthRequest, world: TruthWorld, limits: TruthLimits) -> Any? {
    switch request {
    case .getState:
        return TruthApi.state(world)
    case let .getDifference(pts, _, ptsTotalLimit, date, _):
        return truthDifference(after: pts, date: date, ptsTotalLimit: ptsTotalLimit, world: world, limits: limits)
    case let .getChannelDifference(channelId, pts, limit):
        return truthChannelDifference(channelId, after: pts, limit: limit, world: world, limits: limits)
    case let .getHistory(peer, offsetId, addOffset, limit, maxId, minId):
        return truthHistory(peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId, world: world)
    case let .getReplies(peer, msgId, offsetId, addOffset, limit, maxId, minId):
        return truthHistory(peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId, world: world, including: { $0.replyToTop == msgId })
    case let .searchPinned(peer, topMsgId, offsetId, addOffset, limit, maxId, minId):
        return truthHistory(peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId, world: world, including: { $0.pinned && (topMsgId == nil || $0.replyToTop == topMsgId) })
    case let .getMessages(ids):
        let messages = ids.map { id -> Api.Message in
            return world.accountMessage(id).map(TruthApi.message) ?? TruthApi.messageEmpty(id)
        }
        return StateSyncApi.messages(messages, chats: TruthApi.chats(world), users: TruthApi.users(world))
    case let .channelsGetMessages(channelId, ids):
        let messages = ids.map { id -> Api.Message in
            return world.message(.channel(channelId), id).map(TruthApi.message) ?? TruthApi.messageEmpty(id)
        }
        let topics = TruthApi.topics(of: ids.compactMap { world.message(.channel(channelId), $0) }, in: .channel(channelId), world: world)
        return Api.messages.Messages.channelMessages(.init(flags: 0, pts: world.channelPts[channelId] ?? 0, count: Int32(messages.count), offsetIdOffset: nil, messages: messages, topics: topics, chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .getMessagesReplyTo(ids):
        // Reply targets: the truth world's replies reply to a channel thread's top only, so a private chat's or basic
        // group's message has none.
        let _ = ids
        return StateSyncApi.messages([], chats: TruthApi.chats(world), users: TruthApi.users(world))
    case let .channelsGetMessagesReplyTo(channelId, ids):
        // The message each one replies to (its thread's top), left out when it replies to none or the target is gone,
        // as the server answers `inputMessageReplyTo`.
        // A forum message's target is its topic's root (M5c).
        let chat = TruthPeer.channel(channelId)
        let targets = ids.compactMap { id -> TruthMessage? in
            guard let source = world.message(chat, id), let top = source.replyToTop ?? source.topic else {
                return nil
            }
            return world.message(chat, top)
        }
        let messages = targets.map(TruthApi.message)
        return Api.messages.Messages.channelMessages(.init(flags: 0, pts: world.channelPts[channelId] ?? 0, count: Int32(messages.count), offsetIdOffset: nil, messages: messages, topics: TruthApi.topics(of: targets, in: chat, world: world), chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .getDialogs(folderId, offsetDate, offsetId, offsetPeer, limit):
        // The root list (folder 0) or the archive (folder 1); no other folder exists. The root's first page lists its
        // pinned chats first, in their order; the rest of a list is its unpinned chats by top.
        let inArchive = folderId == 1
        if let folderId, folderId != 0 && !(inArchive && !world.archived.isEmpty) {
            // No such folder, or an empty archive: no dialogs (the model server's answer for any folder but the root).
            return StateSyncApi.dialogs()
        }
        let pinned = inArchive ? [] : world.pinned.filter { truthDialogTop($0, world: world) != nil }
        var ordered = world.chats().filter { world.archived.contains($0) == inArchive && !world.pinned.contains($0) }.compactMap { chat -> (TruthPeer, Int32, Int32)? in
            return truthDialogTop(chat, world: world).map { (chat, $0.date, $0.id) }
        }
        // Newest top first; a tie of date and id (a private chat and a channel share no id space) is broken by the
        // peer, which `offset_peer` names, so the next page starts after the page's last dialog itself.
        let key: (TruthPeer, Int32, Int32) -> (Int32, Int32, Int64) = { peer, date, id in
            return (date, id, peer.peerId.toInt64())
        }
        ordered.sort(by: { lhs, rhs in
            return key(lhs.0, lhs.1, lhs.2) > key(rhs.0, rhs.1, rhs.2)
        })
        var start = 0
        if offsetDate != 0 || offsetId != 0 || offsetPeer != nil {
            let offsetKey = (offsetDate, offsetId, offsetPeer?.peerId.toInt64() ?? Int64.min)
            start = ordered.firstIndex(where: { key($0.0, $0.1, $0.2) < offsetKey }) ?? ordered.count
        }
        let page = Array(ordered[start ..< min(ordered.count, start + Int(limit))])
        let firstPage = offsetDate == 0 && offsetId == 0 && offsetPeer == nil
        let (pageDialogs, messages) = truthDialogs((firstPage ? pinned : []) + page.map { $0.0 }, world: world)
        var dialogs = pageDialogs
        // The root list's first page names a non-empty archive first, as the real server does (`dialogFolder`; M7b,
        // owner, 2026-11-03: "Reset sees the archive (Recommended)"): its newest chat and that chat's top, no message.
        // The app then fetches the archive's first page with the root's.
        if !inArchive && firstPage {
            let archiveNewest = world.chats().filter { world.archived.contains($0) && !world.pinned.contains($0) }.compactMap { chat -> (TruthPeer, Int32, Int32)? in
                return truthDialogTop(chat, world: world).map { (chat, $0.date, $0.id) }
            }.max(by: { key($0.0, $0.1, $0.2) < key($1.0, $1.1, $1.2) })
            if let (chat, _, top) = archiveNewest {
                dialogs.insert(.dialogFolder(.init(flags: 0, folder: .folder(.init(flags: 0, id: 1, title: "Archived Chats", photo: nil)), peer: TruthApi.peer(chat), topMessage: top, unreadMutedPeersCount: 0, unreadUnmutedPeersCount: 0, unreadMutedMessagesCount: 0, unreadUnmutedMessagesCount: 0)), at: 0)
            }
        }
        if start == 0 && page.count == ordered.count {
            return StateSyncApi.dialogs(dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world))
        }
        return StateSyncApi.dialogsSlice(count: Int32(pinned.count + ordered.count), dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world))
    case let .getPinnedDialogs(folderId):
        let (dialogs, messages) = truthDialogs(folderId == 0 ? world.pinned : [], world: world, includesTopless: true)
        return StateSyncApi.peerDialogs(dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world), state: TruthApi.state(world))
    case let .getPeerDialogs(peers):
        let (dialogs, messages) = truthDialogs(peers, world: world)
        return StateSyncApi.peerDialogs(dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world), state: TruthApi.state(world))
    case let .getForumTopics(peer, offsetDate, offsetId, offsetTopic, limit):
        return truthForumTopics(peer, offsetDate: offsetDate, offsetId: offsetId, offsetTopic: offsetTopic, limit: limit, world: world)
    case let .getForumTopicsByID(peer, topics):
        // Each asked topic the forum lists, `forumTopicDeleted` for any other, in the asked order.
        var entries: [Api.ForumTopic] = []
        var tops: [Api.Message] = []
        for topic in topics {
            if world.isForum(peer), case let .channel(forumId) = peer, let listed = world.listedTopic(peer, topic) {
                entries.append(TruthApi.forumTopic(forumId, listed.topic, top: listed.top, world: world))
                tops.append(TruthApi.message(listed.top))
            } else {
                entries.append(.forumTopicDeleted(.init(id: topic)))
            }
        }
        return Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: Int32(entries.count), topics: entries, messages: tops, chats: TruthApi.chats(world), users: TruthApi.users(world), pts: truthForumPts(peer, world: world)))
    case let .getSavedDialogs(parentPeer, offsetDate, offsetId, _, limit):
        // The account's saved messages', or a monoforum's (`parentPeer`, decision 8; any other parent is refused by
        // `truthError`): the monoforum's as `monoForumDialog`.
        let chat = parentPeer ?? .selfUser
        var ordered = world.savedTops(chat)
        let total = ordered.count
        // Pinned saved chats (decision 7): the first page lists the pinned dialogs first, in their order and flagged
        // pinned, the later pages none of them.
        let pinned = (parentPeer == nil && world.shape.pinnedSaved) ? world.savedPinned : []
        if !pinned.isEmpty {
            let rest = ordered.filter { !pinned.contains($0.peer) }
            if offsetDate == 0 && offsetId == 0 {
                ordered = pinned.compactMap { peer in ordered.first(where: { $0.peer == peer }) } + rest
            } else {
                ordered = rest
            }
        }
        var start = 0
        if offsetDate != 0 || offsetId != 0 {
            start = ordered.firstIndex(where: { ($0.top.date, $0.top.id) < (offsetDate, offsetId) }) ?? ordered.count
        }
        let page = Array(ordered[start ..< min(ordered.count, start + Int(max(0, limit)))])
        let dialogs = page.map { parentPeer == nil ? Api.SavedDialog.savedDialog(.init(flags: pinned.contains($0.peer) ? (1 << 2) : 0, peer: .peerUser(.init(userId: $0.peer)), topMessage: $0.top.id)) : TruthApi.monoforumDialog(peer: $0.peer, top: $0.top, in: chat, world: world) }
        let messages = page.map { TruthApi.message($0.top) }
        if start == 0 && page.count == ordered.count && ordered.count == total {
            return Api.messages.SavedDialogs.savedDialogs(.init(dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world)))
        }
        return Api.messages.SavedDialogs.savedDialogsSlice(.init(count: Int32(total), dialogs: dialogs, messages: messages, chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case .getPinnedSavedDialogs:
        // Pinned saved chats (decision 7): the pinned dialogs, in order. Without them, unanswered, as before.
        guard world.shape.pinnedSaved else {
            return nil
        }
        let tops = world.savedTops(.selfUser)
        let pinned = world.savedPinned.compactMap { peer in tops.first(where: { $0.peer == peer }) }
        return Api.messages.SavedDialogs.savedDialogs(.init(dialogs: pinned.map { .savedDialog(.init(flags: 1 << 2, peer: .peerUser(.init(userId: $0.peer)), topMessage: $0.top.id)) }, messages: pinned.map { TruthApi.message($0.top) }, chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .toggleSavedDialogPin(peer, pinned):
        guard world.shape.pinnedSaved else {
            return nil
        }
        if case let .user(userId)? = peer {
            world.toggleSavedPinned(userId, pinned: pinned)
        }
        return Api.Bool.boolTrue
    case let .reorderPinnedSavedDialogs(order):
        guard world.shape.pinnedSaved else {
            return nil
        }
        world.reorderSavedPinned(order.compactMap { peer -> Int64? in
            if case let .user(userId) = peer {
                return userId
            }
            return nil
        })
        return Api.Bool.boolTrue
    case let .getSavedDialogsByID(parentPeer, ids):
        // The asked users' dialogs that exist, in the asked order; a monoforum's as `monoForumDialog`.
        let chat = parentPeer ?? .selfUser
        let tops = world.savedTops(chat)
        let found = ids.compactMap { id -> (peer: Int64, top: TruthMessage)? in
            guard case let .user(userId) = id else {
                return nil
            }
            return tops.first(where: { $0.peer == userId })
        }
        return Api.messages.SavedDialogs.savedDialogs(.init(dialogs: found.map { parentPeer == nil ? Api.SavedDialog.savedDialog(.init(flags: 0, peer: .peerUser(.init(userId: $0.peer)), topMessage: $0.top.id)) : TruthApi.monoforumDialog(peer: $0.peer, top: $0.top, in: chat, world: world) }, messages: found.map { TruthApi.message($0.top) }, chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .readHistory(peer, maxId):
        // A private chat's or basic group's read is an entry of the account's pts (M6a), answered as
        // `affectedMessages`; nothing moved, the pts with no count.
        let answer = world.readHistory(peer, maxId: maxId)
        return Api.messages.AffectedMessages.affectedMessages(.init(pts: answer.pts, ptsCount: answer.ptsCount))
    case let .channelsReadHistory(channelId, maxId):
        world.readChannelHistory(channelId, maxId: maxId)
        return Api.Bool.boolTrue
    case let .getUnread(kind, peer, topMsgId, offsetId, addOffset, limit, maxId, minId):
        // Unread counters' fills (plan 3): the key's unseen messages (a forum topic's with `topMsgId`), paged and counted
        // as `getHistory` pages and counts a chat.
        return truthHistory(peer, offsetId: offsetId, addOffset: addOffset, limit: limit, maxId: maxId, minId: minId, world: world, including: { message in
            let unseen = kind == .mention ? message.mentionUnseen : (kind == .reaction ? message.reactionUnseen : message.pollVotesUnseen)
            return unseen && (topMsgId.map { world.topicId(of: message) == $0 } ?? true)
        })
    case let .readMessageContents(ids):
        // Unread counters read here (plan 2b): an entry of the account's pts when it read anything.
        let answer = world.readContentsFromApp(ids)
        return Api.messages.AffectedMessages.affectedMessages(.init(pts: answer.pts, ptsCount: answer.ptsCount))
    case let .channelsReadMessageContents(channelId, ids):
        world.readContentsFromApp(channelId: channelId, ids)
        return Api.Bool.boolTrue
    case let .readMentions(peer, topMsgId):
        let answer = world.readAllFromApp(peer, topic: topMsgId, kind: .mention)
        return Api.messages.AffectedHistory.affectedHistory(.init(pts: answer.pts, ptsCount: answer.ptsCount, offset: 0))
    case let .readReactions(peer, topMsgId):
        let answer = world.readAllFromApp(peer, topic: topMsgId, kind: .reaction)
        return Api.messages.AffectedHistory.affectedHistory(.init(pts: answer.pts, ptsCount: answer.ptsCount, offset: 0))
    case let .readPollVotes(peer, topMsgId):
        let answer = world.readAllFromApp(peer, topic: topMsgId, kind: .pollVote)
        return Api.messages.AffectedHistory.affectedHistory(.init(pts: answer.pts, ptsCount: answer.ptsCount, offset: 0))
    case let .markDialogUnread(peer, unread):
        if let peer {
            world.markUnread(peer, unread)
        }
        return Api.Bool.boolTrue
    case let .readDiscussion(peer, msgId, readMaxId):
        world.readTopic(peer, topic: msgId, maxId: readMaxId)
        return Api.Bool.boolTrue
    case let .reorderPinnedDialogs(folderId, order):
        // The outbox (M6b): only the root list keeps pinned chats here; another folder's order changes nothing.
        if folderId == 0 {
            world.reorderPinned(order)
        }
        return Api.Bool.boolTrue
    case let .editPeerFolders(peers):
        // One `updateFolderPeers` of the account's pts for the chats that moved, nothing when none did.
        let updates = world.editFolders(peers).map { [truthFolderUpdate($0)] } ?? []
        return StateSyncApi.updates(updates, users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .saveDraft(peer, text):
        world.saveDraft(peer, text: text)
        return Api.Bool.boolTrue
    case let .deleteMessages(ids, _):
        let answer = world.deleteFromApp(ids)
        return Api.messages.AffectedMessages.affectedMessages(.init(pts: answer.pts, ptsCount: answer.ptsCount))
    case let .channelsDeleteMessages(channelId, ids):
        let answer = world.deleteFromApp(channelId: channelId, ids)
        return Api.messages.AffectedMessages.affectedMessages(.init(pts: answer.pts, ptsCount: answer.ptsCount))
    case let .deleteHistory(peer, maxId, _, _):
        // All of it in one answer (offset 0): the app asks no second part.
        let answer = world.clearHistoryFromApp(peer, maxId: maxId)
        return Api.messages.AffectedHistory.affectedHistory(.init(pts: answer.pts, ptsCount: answer.ptsCount, offset: 0))
    case .getDialogFilters:
        // Chat folders (decision 4): the account's, in order; tags off. A world without folders has none.
        return Api.messages.DialogFilters.dialogFilters(.init(flags: 0, filters: world.chatFolders.map(TruthApi.dialogFilter)))
    case let .updateDialogFilter(id, folder):
        world.setChatFolder(id: id, folder)
        return Api.Bool.boolTrue
    case let .updateDialogFiltersOrder(order):
        world.reorderChatFolders(order)
        return Api.Bool.boolTrue
    case .getSuggestedDialogFilters:
        return [Api.DialogFilterSuggested]()
    case .getAllStickers:
        // Stickers and custom emoji (decision 6): the installed sets, in the server's order, always in full (never
        // `allStickersNotModified`). A world without stickers has none.
        return Api.messages.AllStickers.allStickers(.init(hash: 0, sets: world.installedStickerSets(.stickers).compactMap { TruthWorld.stickerSet($0) }.map(TruthApi.stickerSet)))
    case .getEmojiStickers:
        return Api.messages.AllStickers.allStickers(.init(hash: 0, sets: world.installedStickerSets(.emoji).compactMap { TruthWorld.stickerSet($0) }.map(TruthApi.stickerSet)))
    case .getMaskStickers:
        return Api.messages.AllStickers.allStickers(.init(hash: 0, sets: []))
    case let .getStickerSet(id):
        // `truthError` refuses a set the catalog does not have.
        guard let set = TruthWorld.stickerSet(id) else {
            return nil
        }
        return Api.messages.StickerSet.stickerSet(.init(set: TruthApi.stickerSet(set), packs: [], keywords: [], documents: set.documents.map(TruthApi.stickerDocument)))
    case let .installStickerSet(id, archived):
        if archived {
            world.uninstallStickerSet(id)
        } else {
            world.installStickerSet(id)
        }
        return Api.messages.StickerSetInstallResult.stickerSetInstallResultSuccess
    case let .uninstallStickerSet(id):
        world.uninstallStickerSet(id)
        return Api.Bool.boolTrue
    case let .toggleStickerSets(ids, uninstall, archive, unarchive):
        for id in ids {
            if uninstall || archive {
                world.uninstallStickerSet(id)
            } else if unarchive {
                world.installStickerSet(id)
            }
        }
        return Api.Bool.boolTrue
    case let .reorderStickerSets(masks, emoji, order):
        if !masks {
            world.reorderStickerSets(emoji ? .emoji : .stickers, order)
        }
        return Api.Bool.boolTrue
    case let .getCustomEmojiDocuments(ids):
        // The catalog's documents among `ids`, in their order; an unknown id has none.
        return ids.filter { TruthWorld.stickerSet(ofDocument: $0) != nil }.map(TruthApi.stickerDocument)
    case let .getStoriesByID(peer, ids):
        // Stories (decision 5): the live ones among `ids`; a deleted or expired one is left out, as the server leaves
        // out what the account may not see.
        guard case let .user(userId) = peer else {
            return Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: TruthApi.chats(world), users: TruthApi.users(world)))
        }
        let live = ids.compactMap { id -> TruthStory? in
            guard let story = world.story(TruthStoryKey(peer: userId, id: id)), story.live else {
                return nil
            }
            return story
        }
        return Api.stories.Stories.stories(.init(flags: 0, count: Int32(live.count), stories: live.map(TruthApi.storyItem), pinnedToTop: nil, chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .getPeerStories(peer):
        let live: [TruthStory]
        if case let .user(userId) = peer {
            live = (world.stories[userId] ?? []).filter { $0.live }
        } else {
            live = []
        }
        return Api.stories.PeerStories.peerStories(.init(stories: .peerStories(.init(flags: 0, peer: TruthApi.peer(peer), maxReadId: nil, stories: live.map(TruthApi.storyItem))), chats: TruthApi.chats(world), users: TruthApi.users(world)))
    case let .getPeerMaxIDs(peers):
        return peers.map { peer -> Api.RecentStory in
            if case let .user(userId) = peer, let newest = (world.stories[userId] ?? []).last(where: { $0.live }) {
                return .recentStory(.init(flags: 1 << 1, maxId: newest.id))
            }
            return .recentStory(.init(flags: 0, maxId: nil))
        }
    case let .getAvailableReactions(hash):
        // The refresh machine's entries (launch sync time, Part 4a): each answer's hash is the entry's version
        // (`TruthWorld.refreshVersions`), not modified when the app asked with it. No reactions, no bots, no top peers:
        // the oracle judges the versions only.
        let version = world.refreshVersion(.availableReactions)
        if hash == version {
            return Api.messages.AvailableReactions.availableReactionsNotModified
        }
        return Api.messages.AvailableReactions.availableReactions(.init(hash: version, reactions: []))
    case let .getAttachMenuBots(hash):
        let version = world.refreshVersion(.attachMenuBots)
        if hash == Int64(version) {
            return Api.AttachMenuBots.attachMenuBotsNotModified
        }
        return Api.AttachMenuBots.attachMenuBots(.init(hash: Int64(version), bots: [], users: []))
    case let .getAppConfig(hash):
        // The configuration carries the session's `pts_total_limit` (`TruthWorld.appConfigurationPtsTotalLimit`): a new
        // one replaces the stored one whole, and without it the app would fall back to its default limit.
        let version = world.refreshVersion(.appConfiguration)
        if hash == version {
            return Api.help.AppConfig.appConfigNotModified
        }
        var values: [Api.JSONObjectValue] = []
        if let limit = world.appConfigurationPtsTotalLimit {
            values.append(.jsonObjectValue(.init(key: "pts_total_limit", value: .jsonNumber(.init(value: Double(limit))))))
        }
        return Api.help.AppConfig.appConfig(.init(hash: version, config: .jsonObject(.init(value: values))))
    case .getTopPeers:
        // Always in full (the app asks with hash 0: a not-modified answer would clear its list).
        return Api.contacts.TopPeers.topPeers(.init(categories: [], chats: [], users: []))
    case .other:
        return nil
    }
}

/// A forum's pts as a topic answer carries it (not marked delivered: the old path drops it, M5c's L-7); 0 for a peer
/// that is no channel.
private func truthForumPts(_ peer: TruthPeer, world: TruthWorld) -> Int32 {
    if case let .channel(channelId) = peer {
        return world.channelPts[channelId] ?? 0
    }
    return 0
}

/// `messages.getForumTopics` (M5c): the forum's listed topics, newest top first (by the top's date, then its id, then
/// the topic), from the first below the offset (none: from the top), `limit` long, with their tops; `count` every listed
/// topic, `pts` the channel's. A peer that is no forum lists none.
private func truthForumTopics(_ peer: TruthPeer, offsetDate: Int32, offsetId: Int32, offsetTopic: Int32, limit: Int32, world: TruthWorld) -> Api.messages.ForumTopics {
    let ordered = world.isForum(peer) ? world.rankedTopics(peer) : []
    var start = 0
    if offsetDate != 0 || offsetId != 0 || offsetTopic != 0 {
        start = ordered.firstIndex(where: { ($0.top.date, $0.top.id, $0.topic.id) < (offsetDate, offsetId, offsetTopic) }) ?? ordered.count
    }
    let page = Array(ordered[start ..< min(ordered.count, start + Int(max(0, limit)))])
    var topics: [Api.ForumTopic] = []
    if case let .channel(forumId) = peer {
        topics = page.map { TruthApi.forumTopic(forumId, $0.topic, top: $0.top, world: world) }
    }
    return .forumTopics(.init(flags: 0, topIcons: nil, count: Int32(ordered.count), topics: topics, messages: page.map { TruthApi.message($0.top) }, chats: TruthApi.chats(world), users: TruthApi.users(world), pts: truthForumPts(peer, world: world)))
}

/// `getHistory`: the chat's messages inside `minId < id < maxId` (a 0 bound is no bound), newest first; the window
/// starts at the first one older than `offsetId` (0: the newest), moved by `addOffset`, `limit` long. The whole
/// chat answers `.messages`, a part `.messagesSlice` with the total and `offsetIdOffset` (1 + how many are newer
/// than `offsetId`); a channel answers `.channelMessages` with its pts.
private func truthHistory(_ peer: TruthPeer, offsetId: Int32, addOffset: Int32, limit: Int32, maxId: Int32, minId: Int32, world: TruthWorld, including: (TruthMessage) -> Bool = { _ in true }) -> Api.messages.Messages {
    let all = world.existing(peer).filter(including)
    let filtered = all.reversed().filter { message in
        return (maxId == 0 || message.id < maxId) && (minId == 0 || message.id > minId)
    }
    let index = offsetId == 0 ? 0 : (filtered.firstIndex(where: { $0.id < offsetId }) ?? filtered.count)
    let lower = max(0, min(filtered.count, index + Int(addOffset)))
    let upper = max(lower, min(filtered.count, index + Int(addOffset) + Int(limit)))
    let windowMessages = Array(filtered[lower ..< upper])
    let window = windowMessages.map(TruthApi.message)
    let offsetIdOffset = Int32(1 + filtered.filter({ $0.id > offsetId }).count)
    if case let .channel(channelId) = peer {
        return .channelMessages(.init(flags: 1 << 2, pts: world.channelPts[channelId] ?? 0, count: Int32(all.count), offsetIdOffset: offsetIdOffset, messages: window, topics: TruthApi.topics(of: windowMessages, in: peer, world: world), chats: TruthApi.chats(world), users: TruthApi.users(world)))
    }
    if window.count == all.count {
        return StateSyncApi.messages(window, chats: TruthApi.chats(world), users: TruthApi.users(world))
    }
    return .messagesSlice(.init(flags: 1 << 2, count: Int32(all.count), nextRate: nil, offsetIdOffset: offsetIdOffset, searchFlood: nil, messages: window, topics: [], chats: TruthApi.chats(world), users: TruthApi.users(world)))
}

/// `getDifference`: empty at the world's pts; `differenceTooLong` past `ptsTotalLimit`; else the log after `pts`, at
/// most `limits.differenceSlice` entries. New messages that still exist go in `new_messages` as they are now; each
/// deletion is an `updateDeleteMessages`, each edit of a message older than `pts` an `updateEditMessage`; every
/// channel with entries the app has not been sent gets an `updateChannelTooLong`.
///
/// With `TruthShape.differenceCarries` (the owner's Q5 answer: "Yes, difference carries them") it also carries what was
/// made elsewhere with no pts after `date`, the app's: drafts, the root list's pinned order, channels' and topics'
/// reads (`TruthWorld.sideEvents`), and the app is told them; a window with only those is a difference at the same pts.
private func truthDifference(after pts: Int32, date: Int32, ptsTotalLimit: Int32?, world: TruthWorld, limits: TruthLimits) -> Api.updates.Difference {
    let side = world.shape.differenceCarries ? world.sideEvents(after: date) : []
    if pts >= world.pts {
        if !side.isEmpty {
            return StateSyncApi.difference(newMessages: [], otherUpdates: truthSideUpdates(side, world: world), chats: TruthApi.chats(world), users: TruthApi.users(world), state: TruthApi.state(world))
        }
        return StateSyncApi.differenceEmpty(date: world.date, seq: world.seq)
    }
    if let ptsTotalLimit, world.pts - pts > ptsTotalLimit {
        return StateSyncApi.differenceTooLong(pts: world.pts)
    }
    let entries = world.accountLog(after: pts)
    let taken = Array(entries.prefix(limits.differenceSlice))
    let isSlice = taken.count < entries.count
    var newMessages: [Api.Message] = []
    var otherUpdates: [Api.Update] = []
    var createdInRange = Set<Int32>()
    for entry in taken {
        switch entry.event {
        case let .newMessage(message):
            createdInRange.insert(message.id)
            if let current = world.accountMessage(message.id) {
                newMessages.append(TruthApi.message(current))
            }
        case let .edit(message):
            if !createdInRange.contains(message.id), let current = world.accountMessage(message.id) {
                otherUpdates.append(.updateEditMessage(.init(message: TruthApi.message(current), pts: entry.pts, ptsCount: entry.ptsCount)))
            }
        case let .delete(_, ids):
            otherUpdates.append(.updateDeleteMessages(.init(messages: ids, pts: entry.pts, ptsCount: entry.ptsCount)))
        case let .read(chat, outbox, maxId):
            otherUpdates.append(truthReadUpdate(chat, outbox: outbox, maxId: maxId, pts: entry.pts, ptsCount: entry.ptsCount, world: world))
            world.noteDeliveredRead(chat, inbox: outbox ? nil : maxId, outbox: outbox ? maxId : nil)
        case let .readContents(_, _, ids):
            otherUpdates.append(.updateReadMessagesContents(.init(flags: 0, messages: ids, pts: entry.pts, ptsCount: entry.ptsCount, date: nil)))
        case .readTopic, .pinnedOrder, .draft, .chatFolders, .stickerSets, .story, .savedPinnedOrder, .reaction, .pollVote, .refresh:
            break
        case .folder:
            otherUpdates.append(truthFolderUpdate(entry))
        }
    }
    for channelId in world.channels where !world.leftChannels.contains(channelId) {
        if let channelPts = world.channelPts[channelId], channelPts > (world.deliveredChannelPts[channelId] ?? 0) {
            // With the channel's newest message (flags.1, as the server sends it), which ranks it for the first page.
            let top = truthDialogTop(.channel(channelId), world: world).map { (id: $0.id, date: $0.date) }
            otherUpdates.append(StateSyncApi.updateChannelTooLong(channelId: channelId, pts: channelPts, top: top))
        }
    }
    otherUpdates.append(contentsOf: truthSideUpdates(side, world: world))
    if isSlice {
        return StateSyncApi.differenceSlice(newMessages: newMessages, otherUpdates: otherUpdates, chats: TruthApi.chats(world), users: TruthApi.users(world), intermediateState: TruthApi.state(world, pts: taken.last!.pts))
    }
    return StateSyncApi.difference(newMessages: newMessages, otherUpdates: otherUpdates, chats: TruthApi.chats(world), users: TruthApi.users(world), state: TruthApi.state(world))
}

/// The events made elsewhere with no pts a difference carries (the owner's Q5 answer), as the server pushes them, oldest
/// first; the app is told each: a draft (`noteDeliveredDraft`), a channel's read (`noteDeliveredRead`), the pinned order
/// (`carriedPinnedOrder`, for the session). A topic's read is carried but, as everywhere, not held against the app.
private func truthSideUpdates(_ events: [(date: Int32, event: TruthEvent)], world: TruthWorld) -> [Api.Update] {
    var updates: [Api.Update] = []
    for (date, event) in events {
        switch event {
        case let .draft(chat, text):
            // Dated when it was made, as its push was: the app orders it against its own draft by that date.
            updates.append(.updateDraftMessage(.init(flags: 0, peer: TruthApi.peer(chat), topMsgId: nil, savedPeerId: nil, draft: truthDraft(text, date: date))))
            world.noteDeliveredDraft(chat, text: text)
        case let .pinnedOrder(order):
            updates.append(.updatePinnedDialogs(.init(flags: 1 << 0, folderId: nil, order: order.map { .dialogPeer(.init(peer: TruthApi.peer($0))) })))
            world.carriedPinnedOrder = order
        case let .savedPinnedOrder(order):
            // Pinned saved chats (decision 7).
            updates.append(.updatePinnedSavedDialogs(.init(flags: 1 << 0, order: order.map { .dialogPeer(.init(peer: .peerUser(.init(userId: $0)))) })))
            world.carriedSavedPinnedOrder = order
        case let .read(chat, outbox, maxId):
            guard case let .channel(channelId) = chat else {
                continue
            }
            if outbox {
                updates.append(.updateReadChannelOutbox(.init(channelId: channelId, maxId: maxId)))
                world.noteDeliveredRead(chat, outbox: maxId)
            } else {
                updates.append(.updateReadChannelInbox(.init(flags: 0, folderId: nil, channelId: channelId, maxId: maxId, stillUnreadCount: world.unreadAbove(chat, maxId), pts: world.channelPts[channelId] ?? 0)))
                world.noteDeliveredRead(chat, inbox: maxId)
            }
        case let .readTopic(forum, topic, maxId):
            guard case let .channel(channelId) = forum else {
                continue
            }
            updates.append(.updateReadChannelDiscussionInbox(.init(flags: 0, channelId: channelId, topMsgId: topic, readMaxId: maxId, broadcastId: nil, broadcastPost: nil)))
        case let .readContents(chat, topic, ids):
            if case let .channel(channelId) = chat {
                updates.append(truthChannelReadContents(channelId: channelId, topic: topic, ids: ids))
            }
        case let .reaction(chat, id):
            if let update = truthReactionUpdate(chat, id: id, world: world) {
                updates.append(update)
            }
        case let .pollVote(chat, id):
            if let update = truthPollUpdate(chat, id: id, world: world) {
                updates.append(update)
            }
        default:
            continue
        }
    }
    return updates
}

/// A draft as the server sends it (M6b, decision 9): empty, cleared, or the text, dated `date`.
func truthDraft(_ text: String, date: Int32) -> Api.DraftMessage {
    return text.isEmpty ? .draftMessageEmpty(.init(flags: 1 << 0, date: date, aiStyle: nil)) : .draftMessage(.init(flags: 0, replyTo: nil, message: text, entities: nil, media: nil, date: date, effect: nil, suggestedPost: nil, richMessage: nil, aiStyle: nil))
}

/// `getChannelDifference`: empty at the channel's pts; `channelDifferenceTooLong` more than
/// `limits.channelDifferenceTooLong` behind (the dialog at the pts now and the newest messages); else the log after
/// `pts`, at most `limit` entries, `final` when that is all of it.
private func truthChannelDifference(_ channelId: Int64, after pts: Int32, limit: Int32, world: TruthWorld, limits: TruthLimits) -> Api.updates.ChannelDifference {
    let chat = TruthPeer.channel(channelId)
    let channelPts = world.channelPts[channelId] ?? 0
    if pts >= channelPts {
        world.deliveredChannelPts[channelId] = channelPts
        return StateSyncApi.channelDifferenceEmpty(pts: channelPts)
    }
    if channelPts - pts > Int32(limits.channelDifferenceTooLong) {
        let newest = world.existing(chat).suffix(limits.channelTooLongMessages).reversed().map(TruthApi.message)
        let top = world.existing(chat).last?.id ?? 0
        let dialog = truthDialog(chat, top: top, world: world)
        return StateSyncApi.channelDifferenceTooLong(dialog: dialog, messages: newest, chats: TruthApi.chats(world), users: TruthApi.users(world))
    }
    let entries = world.channelLog(channelId, after: pts)
    let taken = Array(entries.prefix(Int(max(1, limit))))
    var newMessages: [Api.Message] = []
    var otherUpdates: [Api.Update] = []
    var createdInRange = Set<Int32>()
    for entry in taken {
        switch entry.event {
        case let .newMessage(message):
            createdInRange.insert(message.id)
            if let current = world.message(chat, message.id) {
                newMessages.append(TruthApi.message(current))
            }
        case let .edit(message):
            if !createdInRange.contains(message.id), let current = world.message(chat, message.id) {
                otherUpdates.append(.updateEditChannelMessage(.init(message: TruthApi.message(current), pts: entry.pts, ptsCount: entry.ptsCount)))
            }
        case let .delete(_, ids):
            otherUpdates.append(StateSyncApi.updateDeleteChannelMessages(channelId: channelId, messages: ids, pts: entry.pts, ptsCount: entry.ptsCount))
        case .read, .readTopic, .folder, .pinnedOrder, .draft, .chatFolders, .stickerSets, .story, .savedPinnedOrder, .readContents, .reaction, .pollVote, .refresh:
            // A channel's reads, reads of contents and reactions are pushed, never in its log; the outbox's entries are the
            // account's (M6b).
            break
        }
    }
    let newPts = taken.last!.pts
    world.deliveredChannelPts[channelId] = max(world.deliveredChannelPts[channelId] ?? 0, newPts)
    return StateSyncApi.channelDifference(pts: newPts, isFinal: taken.count == entries.count, newMessages: newMessages, otherUpdates: otherUpdates, chats: TruthApi.chats(world), users: TruthApi.users(world))
}

/// A private chat's or basic group's read as an update (M6a): `updateReadHistoryInbox` with the messages still unread
/// above it now, or `updateReadHistoryOutbox`.
func truthReadUpdate(_ chat: TruthPeer, outbox: Bool, maxId: Int32, pts: Int32, ptsCount: Int32, world: TruthWorld) -> Api.Update {
    if outbox {
        return .updateReadHistoryOutbox(.init(peer: TruthApi.peer(chat), maxId: maxId, pts: pts, ptsCount: ptsCount))
    }
    return .updateReadHistoryInbox(.init(flags: 0, folderId: nil, peer: TruthApi.peer(chat), topMsgId: nil, maxId: maxId, stillUnreadCount: world.unreadAbove(chat, maxId), pts: pts, ptsCount: ptsCount))
}

/// The outbox's folder entry as an update (M6b): `updateFolderPeers` with the chats that moved, in the account's pts.
func truthFolderUpdate(_ entry: TruthLogEntry) -> Api.Update {
    guard case let .folder(peers) = entry.event else {
        preconditionFailure("truth world: a folder update of \(entry.event)")
    }
    return .updateFolderPeers(.init(folderPeers: peers.map { .folderPeer(.init(peer: TruthApi.peer($0.peer), folderId: $0.folderId)) }, pts: entry.pts, ptsCount: entry.ptsCount))
}
