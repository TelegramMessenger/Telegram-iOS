import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

/// One text for an answer, a log entry and a server summary, built the same way from the truth server's Api values
/// and from the Lean model's (`ServerModelDifferentialTests`). Both sides print through `ServerModelCanonical`'s line
/// helpers, which take primitive values, so equal answers print equal text. Every field the model represents is
/// printed; message text and the answers' `chats`/`users` (constant per shape) are not.
enum ServerModelCanonical {
    static func optional<T>(_ value: T?) -> String {
        return value.map { "\($0)" } ?? "-"
    }

    /// A forum topic's or a saved message's own fields (M5c), only where it has them.
    static func topicFields(topic: Int64?, createsTopic: Bool, savedPeer: Int64?) -> String {
        var text = ""
        if let topic {
            text += " topic=\(topic)"
        }
        if createsTopic {
            text += " createsTopic"
        }
        if let savedPeer {
            text += " saved=\(savedPeer)"
        }
        return text
    }

    static func message(peer: String, id: Int64, date: Int64, outgoing: Bool, fromId: Int64?, post: Bool, editDate: Int64?, topic: Int64?, createsTopic: Bool, savedPeer: Int64?) -> String {
        return "msg \(peer) \(id) date=\(date) out=\(outgoing ? 1 : 0) from=\(optional(fromId)) post=\(post ? 1 : 0) edit=\(optional(editDate))" + self.topicFields(topic: topic, createsTopic: createsTopic, savedPeer: savedPeer)
    }

    static func empty(id: Int64) -> String {
        return "empty \(id)"
    }

    static func historyClear(peer: String, id: Int64, date: Int64) -> String {
        return "clear \(peer) \(id) date=\(date)"
    }

    static func dialog(peer: String, top: Int64, readInbox: Int64, readOutbox: Int64, unread: Int64, pts: Int64?, unreadMark: Bool, pinned: Bool, folderId: Int64?) -> String {
        return "dialog \(peer) top=\(top) in=\(readInbox) out=\(readOutbox) unread=\(unread) pts=\(optional(pts))" + (unreadMark ? " marked" : "") + (pinned ? " pinned" : "") + (folderId.map { " folder=\($0)" } ?? "")
    }

    /// The archive's entry in the root list (`dialogFolder`, M7b): its newest chat and that chat's top.
    static func archiveFolder(peer: String, top: Int64) -> String {
        return "archive folder \(peer) top=\(top)"
    }

    /// Chats moved to or from the archive (M6b): `updateFolderPeers`, or the server's entry.
    static func folders(_ peers: [(peer: String, folderId: Int64)], pts: Int64, ptsCount: Int64) -> String {
        return "folders [\(peers.map { "\($0.peer):\($0.folderId)" }.joined(separator: ","))] pts=\(pts) count=\(ptsCount)"
    }

    /// The outbox's copies (M6b): the pinned chats in order, the archived chats and the drafts in the chats' order.
    static func outbox(pinned: [String], archived: [String], drafts: [(chat: String, text: String)]) -> String {
        return "pinned [\(pinned.joined(separator: ","))] archived [\(archived.joined(separator: ","))] drafts [\(drafts.map { "\($0.chat):\($0.text)" }.joined(separator: ","))]"
    }

    /// A private chat's or basic group's read update (M6a).
    static func readUpdate(peer: String, outbox: Bool, maxId: Int64, stillUnread: Int64?, pts: Int64, ptsCount: Int64) -> String {
        return "read\(outbox ? "Outbox" : "Inbox") \(peer) max=\(maxId) unread=\(optional(stillUnread)) pts=\(pts) count=\(ptsCount)"
    }

    /// A read the server made (M6a): an entry of the account's pts, or a channel's (pts 0).
    static func readEntry(peer: String, outbox: Bool, maxId: Int64, pts: Int64, ptsCount: Int64) -> String {
        return "read pts=\(pts) count=\(ptsCount) \(peer) \(outbox ? "outbox" : "inbox") \(maxId)"
    }

    /// A chat's read marks as the server holds them (M6a).
    static func readMarks(peer: String, inbox: Int64, outbox: Int64, markedUnread: Bool) -> String {
        return "marks \(peer) in=\(inbox) out=\(outbox) marked=\(markedUnread ? 1 : 0)"
    }

    static func state(pts: Int64, qts: Int64, date: Int64, seq: Int64) -> String {
        return "state pts=\(pts) qts=\(qts) date=\(date) seq=\(seq)"
    }

    static func edit(channel: Bool, message: String, pts: Int64, ptsCount: Int64) -> String {
        return "\(channel ? "editChannel" : "edit") pts=\(pts) count=\(ptsCount) \(message)"
    }

    static func delete(channelId: Int64?, ids: [Int64], pts: Int64, ptsCount: Int64) -> String {
        let ids = ids.map { "\($0)" }.joined(separator: ",")
        if let channelId {
            return "deleteChannel \(channelId) [\(ids)] pts=\(pts) count=\(ptsCount)"
        }
        return "delete [\(ids)] pts=\(pts) count=\(ptsCount)"
    }

    static func channelTooLong(channelId: Int64, pts: Int64?) -> String {
        return "tooLong \(channelId) pts=\(optional(pts))"
    }

    static func serverMessage(chat: String, id: Int64, author: Int64?, outgoing: Bool, date: Int64, editDate: Int64?, topic: Int64?, createsTopic: Bool, savedPeer: Int64?) -> String {
        return "\(chat) \(id) author=\(optional(author)) out=\(outgoing ? 1 : 0) date=\(date) edit=\(optional(editDate))" + self.topicFields(topic: topic, createsTopic: createsTopic, savedPeer: savedPeer)
    }

    static func forumTopic(id: Int64, date: Int64, top: Int64, readInbox: Int64, readOutbox: Int64, unread: Int64, closed: Bool, hidden: Bool, pinned: Bool) -> String {
        return "topic \(id) date=\(date) top=\(top) in=\(readInbox) out=\(readOutbox) unread=\(unread) closed=\(closed ? 1 : 0) hidden=\(hidden ? 1 : 0) pinned=\(pinned ? 1 : 0)"
    }

    static func forumTopicDeleted(id: Int64) -> String {
        return "topicDeleted \(id)"
    }

    static func savedDialog(peer: Int64, top: Int64) -> String {
        return "savedDialog \(peer) top=\(top)"
    }

    /// A forum's topic as the server holds it.
    static func serverTopic(id: Int64, date: Int64, closed: Bool, hidden: Bool, pinned: Bool, maxId: Int64, read: Int64) -> String {
        return "topic \(id) date=\(date) closed=\(closed ? 1 : 0) hidden=\(hidden ? 1 : 0) pinned=\(pinned ? 1 : 0) max=\(maxId) read=\(read)"
    }

    static func lines(_ head: String, _ body: [String]) -> String {
        return ([head] + body.map { "  " + $0 }).joined(separator: "\n")
    }
}

// MARK: - The truth server's side

private func truthPeerText(_ peer: Api.Peer) -> String {
    switch peer {
    case let .peerUser(data):
        // The account's own chat is `selfUser` on both sides (its saved messages, M5c).
        return data.userId == TruthWorld.accountId ? "self" : "user\(data.userId)"
    case let .peerChat(data):
        return "chat\(data.chatId)"
    case let .peerChannel(data):
        return "channel\(data.channelId)"
    }
}

private func truthMessageText(_ message: Api.Message) -> String {
    switch message {
    case let .message(data):
        var fromId: Int64?
        if case let .peerUser(user)? = data.fromId {
            fromId = user.userId
        }
        var topic: Int64?
        if case let .messageReplyHeader(reply)? = data.replyTo, (reply.flags & (1 << 3)) != 0 {
            topic = reply.replyToMsgId.map(Int64.init)
        }
        var savedPeer: Int64?
        if case let .peerUser(user)? = data.savedPeerId {
            savedPeer = user.userId
        }
        return ServerModelCanonical.message(peer: truthPeerText(data.peerId), id: Int64(data.id), date: Int64(data.date), outgoing: (data.flags & (1 << 1)) != 0, fromId: fromId, post: (data.flags & (1 << 14)) != 0, editDate: data.editDate.map(Int64.init), topic: topic, createsTopic: false, savedPeer: savedPeer)
    case let .messageService(data):
        if case .messageActionTopicCreate = data.action {
            var fromId: Int64?
            if case let .peerUser(user)? = data.fromId {
                fromId = user.userId
            }
            return ServerModelCanonical.message(peer: truthPeerText(data.peerId), id: Int64(data.id), date: Int64(data.date), outgoing: (data.flags & (1 << 1)) != 0, fromId: fromId, post: (data.flags & (1 << 14)) != 0, editDate: nil, topic: nil, createsTopic: true, savedPeer: nil)
        }
        return ServerModelCanonical.historyClear(peer: truthPeerText(data.peerId), id: Int64(data.id), date: Int64(data.date))
    case let .messageEmpty(data):
        return ServerModelCanonical.empty(id: Int64(data.id))
    }
}

private func truthStateText(_ state: Api.updates.State) -> String {
    switch state {
    case let .state(data):
        return ServerModelCanonical.state(pts: Int64(data.pts), qts: Int64(data.qts), date: Int64(data.date), seq: Int64(data.seq))
    }
}

private func truthDialogText(_ dialog: Api.Dialog) -> String {
    switch dialog {
    case let .dialog(data):
        return ServerModelCanonical.dialog(peer: truthPeerText(data.peer), top: Int64(data.topMessage), readInbox: Int64(data.readInboxMaxId), readOutbox: Int64(data.readOutboxMaxId), unread: Int64(data.unreadCount), pts: data.pts.map(Int64.init), unreadMark: (data.flags & (1 << 3)) != 0, pinned: (data.flags & (1 << 2)) != 0, folderId: data.folderId.map(Int64.init))
    case let .dialogFolder(data):
        return ServerModelCanonical.archiveFolder(peer: truthPeerText(data.peer), top: Int64(data.topMessage))
    default:
        return "dialog \(dialog)"
    }
}

private func truthUpdateText(_ update: Api.Update) -> String {
    switch update {
    case let .updateEditMessage(data):
        return ServerModelCanonical.edit(channel: false, message: truthMessageText(data.message), pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateEditChannelMessage(data):
        return ServerModelCanonical.edit(channel: true, message: truthMessageText(data.message), pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateDeleteMessages(data):
        return ServerModelCanonical.delete(channelId: nil, ids: data.messages.map(Int64.init), pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateDeleteChannelMessages(data):
        return ServerModelCanonical.delete(channelId: data.channelId, ids: data.messages.map(Int64.init), pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateChannelTooLong(data):
        return ServerModelCanonical.channelTooLong(channelId: data.channelId, pts: data.pts.map(Int64.init))
    case let .updateReadHistoryInbox(data):
        return ServerModelCanonical.readUpdate(peer: truthPeerText(data.peer), outbox: false, maxId: Int64(data.maxId), stillUnread: Int64(data.stillUnreadCount), pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateReadHistoryOutbox(data):
        return ServerModelCanonical.readUpdate(peer: truthPeerText(data.peer), outbox: true, maxId: Int64(data.maxId), stillUnread: nil, pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    case let .updateFolderPeers(data):
        let peers = data.folderPeers.map { folderPeer -> (peer: String, folderId: Int64) in
            switch folderPeer {
            case let .folderPeer(item):
                return (truthPeerText(item.peer), Int64(item.folderId))
            }
        }
        return ServerModelCanonical.folders(peers, pts: Int64(data.pts), ptsCount: Int64(data.ptsCount))
    default:
        return "update \(update)"
    }
}

private func truthForumTopicText(_ topic: Api.ForumTopic) -> String {
    switch topic {
    case let .forumTopic(data):
        return ServerModelCanonical.forumTopic(id: Int64(data.id), date: Int64(data.date), top: Int64(data.topMessage), readInbox: Int64(data.readInboxMaxId), readOutbox: Int64(data.readOutboxMaxId), unread: Int64(data.unreadCount), closed: (data.flags & (1 << 2)) != 0, hidden: (data.flags & (1 << 6)) != 0, pinned: (data.flags & (1 << 3)) != 0)
    case let .forumTopicDeleted(data):
        return ServerModelCanonical.forumTopicDeleted(id: Int64(data.id))
    }
}

private func truthSavedDialogText(_ dialog: Api.SavedDialog) -> String {
    switch dialog {
    case let .savedDialog(data):
        var peer: Int64 = -1
        if case let .peerUser(user) = data.peer {
            peer = user.userId
        }
        return ServerModelCanonical.savedDialog(peer: peer, top: Int64(data.topMessage))
    default:
        return "savedDialog \(dialog)"
    }
}

/// The truth server's answer (`truthAnswer`'s result) as text; nil is `unanswered`.
func canonicalTruthAnswer(_ value: Any?) -> String {
    guard let value else {
        return "unanswered"
    }
    let messages = { (list: [Api.Message]) in list.map(truthMessageText) }
    switch value {
    case let state as Api.updates.State:
        return truthStateText(state)
    case let difference as Api.updates.Difference:
        switch difference {
        case let .differenceEmpty(data):
            return "differenceEmpty date=\(data.date) seq=\(data.seq)"
        case let .differenceTooLong(data):
            return "differenceTooLong pts=\(data.pts)"
        case let .difference(data):
            return ServerModelCanonical.lines("difference", messages(data.newMessages) + data.otherUpdates.map(truthUpdateText) + [truthStateText(data.state)])
        case let .differenceSlice(data):
            return ServerModelCanonical.lines("differenceSlice", messages(data.newMessages) + data.otherUpdates.map(truthUpdateText) + [truthStateText(data.intermediateState)])
        }
    case let difference as Api.updates.ChannelDifference:
        switch difference {
        case let .channelDifferenceEmpty(data):
            return "channelDifferenceEmpty pts=\(data.pts)"
        case let .channelDifferenceTooLong(data):
            return ServerModelCanonical.lines("channelDifferenceTooLong", [truthDialogText(data.dialog)] + messages(data.messages))
        case let .channelDifference(data):
            return ServerModelCanonical.lines("channelDifference pts=\(data.pts) final=\((data.flags & 1) != 0 ? 1 : 0)", messages(data.newMessages) + data.otherUpdates.map(truthUpdateText))
        }
    case let answer as Api.messages.Messages:
        switch answer {
        case let .messages(data):
            return ServerModelCanonical.lines("messages", messages(data.messages))
        case let .messagesSlice(data):
            return ServerModelCanonical.lines("messagesSlice count=\(data.count) offset=\(ServerModelCanonical.optional(data.offsetIdOffset))", messages(data.messages))
        case let .channelMessages(data):
            return ServerModelCanonical.lines("channelMessages pts=\(data.pts) count=\(data.count) offset=\(ServerModelCanonical.optional(data.offsetIdOffset))", messages(data.messages))
        case .messagesNotModified:
            return "messagesNotModified"
        }
    case let answer as Api.messages.Dialogs:
        switch answer {
        case let .dialogs(data):
            return ServerModelCanonical.lines("dialogs", data.dialogs.map(truthDialogText) + messages(data.messages))
        case let .dialogsSlice(data):
            return ServerModelCanonical.lines("dialogsSlice count=\(data.count)", data.dialogs.map(truthDialogText) + messages(data.messages))
        case .dialogsNotModified:
            return "dialogsNotModified"
        }
    case let answer as Api.messages.PeerDialogs:
        switch answer {
        case let .peerDialogs(data):
            return ServerModelCanonical.lines("peerDialogs", data.dialogs.map(truthDialogText) + messages(data.messages) + [truthStateText(data.state)])
        }
    case let answer as Api.messages.ForumTopics:
        let data = answer.payload
        return ServerModelCanonical.lines("forumTopics count=\(data.count) pts=\(data.pts)", data.topics.map(truthForumTopicText) + messages(data.messages))
    case let answer as Api.messages.SavedDialogs:
        switch answer {
        case let .savedDialogs(data):
            return ServerModelCanonical.lines("savedDialogs", data.dialogs.map(truthSavedDialogText) + messages(data.messages))
        case let .savedDialogsSlice(data):
            return ServerModelCanonical.lines("savedDialogsSlice count=\(data.count)", data.dialogs.map(truthSavedDialogText) + messages(data.messages))
        case .savedDialogsNotModified:
            return "savedDialogsNotModified"
        }
    case let answer as Api.messages.AffectedMessages:
        switch answer {
        case let .affectedMessages(data):
            return "affectedMessages pts=\(data.pts) count=\(data.ptsCount)"
        }
    case let answer as Api.Bool:
        switch answer {
        case .boolTrue:
            return "bool 1"
        case .boolFalse:
            return "bool 0"
        }
    case let answer as Api.messages.AffectedHistory:
        switch answer {
        case let .affectedHistory(data):
            return "affectedHistory pts=\(data.pts) count=\(data.ptsCount) offset=\(data.offset)"
        }
    case let answer as Api.Updates:
        switch answer {
        case let .updates(data):
            return ServerModelCanonical.lines("updates", data.updates.map(truthUpdateText))
        default:
            return "updates \(answer)"
        }
    default:
        return "unknown \(type(of: value))"
    }
}

/// A truth log entry (`TruthWorld`'s mutations) as text; nil is `none`.
func canonicalTruthEntry(_ entry: TruthLogEntry?) -> String {
    guard let entry else {
        return "none"
    }
    let message = { (m: TruthMessage) in
        ServerModelCanonical.serverMessage(chat: m.chat.description, id: Int64(m.id), author: m.fromUserId, outgoing: m.outgoing, date: Int64(m.date), editDate: m.editDate.map(Int64.init), topic: m.topic.map(Int64.init), createsTopic: m.createsTopic, savedPeer: m.savedPeer)
    }
    switch entry.event {
    case let .newMessage(m):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) new \(message(m))"
    case let .edit(m):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) edit \(message(m))"
    case let .delete(chat, ids):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) delete \(chat.description) [\(ids.map { "\($0)" }.joined(separator: ","))]"
    case let .read(chat, outbox, maxId):
        return ServerModelCanonical.readEntry(peer: chat.description, outbox: outbox, maxId: Int64(maxId), pts: Int64(entry.pts), ptsCount: Int64(entry.ptsCount))
    case let .readTopic(forum, topic, maxId):
        return "readTopic \(forum.description) \(topic) \(maxId)"
    case let .folder(peers):
        return ServerModelCanonical.folders(peers.map { ($0.peer.description, Int64($0.folderId)) }, pts: Int64(entry.pts), ptsCount: Int64(entry.ptsCount))
    case let .pinnedOrder(order):
        return "pinnedOrder [\(order.map { $0.description }.joined(separator: ","))]"
    case let .savedPinnedOrder(order):
        return "savedPinnedOrder \(order)"
    case let .draft(chat, text):
        return "draft \(chat.description):\(text)"
    case let .chatFolders(push):
        return "chatFolders \(push)"
    case let .stickerSets(push):
        return "stickerSets \(push)"
    case let .story(key, deleted):
        // Stories (decision 5) are left out of the model diff (decision 3): no model server has them.
        return "story \(key)\(deleted ? " deleted" : "")"
    case let .readContents(chat, topic, ids):
        // Unread counters (`TruthShape.counters`) are left out of the model diff: its shapes never set them.
        return "readContents \(chat.description) \(topic.map { "\($0)" } ?? "-") \(ids)"
    case let .reaction(chat, id):
        return "reaction \(chat.description) \(id)"
    case let .pollVote(chat, id):
        return "pollVote \(chat.description) \(id)"
    case let .refresh(entry):
        // The refresh machine's entries (launch sync time, Part 4a) are left out of the model diff: its shapes never set
        // them.
        return "refresh \(entry.rawValue)"
    }
}

/// The truth world's outbox copies (M6b).
func canonicalTruthOutbox(_ world: TruthWorld) -> String {
    let chats = world.chats()
    return ServerModelCanonical.outbox(pinned: world.pinned.map { $0.description }, archived: chats.filter { world.archived.contains($0) }.map { $0.description }, drafts: chats.compactMap { chat in world.drafts[chat].map { (chat.description, $0) } })
}

/// The truth world's read marks (M6a), in its chats' order (chats without marks left out).
func canonicalTruthReadMarks(_ world: TruthWorld) -> String {
    return world.chats().compactMap { chat -> String? in
        guard let marks = world.readMarks[chat] else {
            return nil
        }
        return ServerModelCanonical.readMarks(peer: chat.description, inbox: Int64(marks.inbox), outbox: Int64(marks.outbox), markedUnread: marks.markedUnread)
    }.joined(separator: "\n")
}

/// The truth world's pts, clock and channels as text.
func canonicalTruthSummary(_ world: TruthWorld) -> String {
    let channels = world.channels.map { id in "\(id):\(world.channelPts[id] ?? 0):\(world.deliveredChannelPts[id] ?? 0)" }
    return "pts=\(world.pts) qts=\(world.qts) seq=\(world.seq) date=\(world.date) hold=\(world.holdsClock ? 1 : 0) channels=[\(channels.joined(separator: ","))]"
}

/// The truth world's messages of `chat`, ascending ids.
func canonicalTruthMessages(_ world: TruthWorld, _ chat: TruthPeer) -> String {
    return world.existing(chat).map { m in
        ServerModelCanonical.serverMessage(chat: m.chat.description, id: Int64(m.id), author: m.fromUserId, outgoing: m.outgoing, date: Int64(m.date), editDate: m.editDate.map(Int64.init), topic: m.topic.map(Int64.init), createsTopic: m.createsTopic, savedPeer: m.savedPeer)
    }.joined(separator: "\n")
}

/// The truth world's topics of `forum` (M5c), ascending ids.
func canonicalTruthTopics(_ world: TruthWorld, _ forum: TruthPeer) -> String {
    return world.topics(forum).sorted(by: { $0.id < $1.id }).map { t in
        ServerModelCanonical.serverTopic(id: Int64(t.id), date: Int64(t.date), closed: t.closed, hidden: t.hidden, pinned: t.pinned, maxId: Int64(t.maxId), read: Int64(t.read))
    }.joined(separator: "\n")
}

// MARK: - The model's side

private func modelPeerText(_ peer: SyncModelPeer) -> String {
    switch peer {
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

private func modelMessageText(_ m: SyncModelWireMessage) -> String {
    return ServerModelCanonical.message(peer: modelPeerText(m.peer), id: Int64(m.id), date: Int64(m.date), outgoing: m.outgoing, fromId: m.fromId.map(Int64.init), post: m.post, editDate: m.editDate.map(Int64.init), topic: m.topic.map(Int64.init), createsTopic: m.createsTopic, savedPeer: m.savedPeer.map(Int64.init))
}

private func modelForumTopicText(_ entry: SyncModelForumTopicEntry) -> String {
    switch entry {
    case let .topic(t):
        return ServerModelCanonical.forumTopic(id: Int64(t.id), date: Int64(t.date), top: Int64(t.topMessage), readInbox: Int64(t.readInboxMaxId), readOutbox: Int64(t.readOutboxMaxId), unread: Int64(t.unreadCount), closed: t.closed, hidden: t.hidden, pinned: t.pinned)
    case let .deleted(id):
        return ServerModelCanonical.forumTopicDeleted(id: Int64(id))
    }
}

private func modelSavedDialogText(_ dialog: SyncModelSavedDialog) -> String {
    return ServerModelCanonical.savedDialog(peer: Int64(dialog.peer), top: Int64(dialog.topMessage))
}

private func modelEntryText(_ entry: SyncModelMessageEntry) -> String {
    switch entry {
    case let .message(m):
        return modelMessageText(m)
    case let .empty(id):
        return ServerModelCanonical.empty(id: Int64(id))
    }
}

private func modelTopText(_ top: SyncModelTopMessage) -> String {
    switch top {
    case let .message(m):
        return modelMessageText(m)
    case let .historyClear(peer, id, date):
        return ServerModelCanonical.historyClear(peer: modelPeerText(peer), id: Int64(id), date: Int64(date))
    }
}

private func modelStateText(_ s: SyncModelWireState) -> String {
    return ServerModelCanonical.state(pts: Int64(s.pts), qts: Int64(s.qts), date: Int64(s.date), seq: Int64(s.seq))
}

private func modelDialogText(_ d: SyncModelDialog) -> String {
    if d.archiveFolder {
        return ServerModelCanonical.archiveFolder(peer: modelPeerText(d.peer), top: Int64(d.topMessage))
    }
    return ServerModelCanonical.dialog(peer: modelPeerText(d.peer), top: Int64(d.topMessage), readInbox: Int64(d.readInboxMaxId), readOutbox: Int64(d.readOutboxMaxId), unread: Int64(d.unreadCount), pts: d.pts.map(Int64.init), unreadMark: d.unreadMark, pinned: d.pinned, folderId: d.folderId.map(Int64.init))
}

private func modelUpdateText(_ update: SyncModelWireUpdate) -> String {
    switch update {
    case let .editMessage(m, pts, ptsCount):
        return ServerModelCanonical.edit(channel: false, message: modelMessageText(m), pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .editChannelMessage(m, pts, ptsCount):
        return ServerModelCanonical.edit(channel: true, message: modelMessageText(m), pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .deleteMessages(ids, pts, ptsCount):
        return ServerModelCanonical.delete(channelId: nil, ids: ids.map { Int64($0) }, pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .deleteChannelMessages(channelId, ids, pts, ptsCount):
        return ServerModelCanonical.delete(channelId: Int64(channelId), ids: ids.map { Int64($0) }, pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .channelTooLong(channelId, pts):
        return ServerModelCanonical.channelTooLong(channelId: Int64(channelId), pts: Int64(pts))
    case let .readHistoryInbox(peer, maxId, stillUnread, pts, ptsCount):
        return ServerModelCanonical.readUpdate(peer: modelPeerText(peer), outbox: false, maxId: Int64(maxId), stillUnread: Int64(stillUnread), pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .readHistoryOutbox(peer, maxId, pts, ptsCount):
        return ServerModelCanonical.readUpdate(peer: modelPeerText(peer), outbox: true, maxId: Int64(maxId), stillUnread: nil, pts: Int64(pts), ptsCount: Int64(ptsCount))
    case let .folderPeers(peers, pts, ptsCount):
        return ServerModelCanonical.folders(peers.map { (modelPeerText($0.peer), Int64($0.folderId)) }, pts: Int64(pts), ptsCount: Int64(ptsCount))
    }
}

/// The model's answer as text; nil is `unanswered`.
func canonicalModelAnswer(_ answer: SyncModelWireAnswer?) -> String {
    guard let answer else {
        return "unanswered"
    }
    let messages = { (list: [SyncModelWireMessage]) in list.map(modelMessageText) }
    let entries = { (list: [SyncModelMessageEntry]) in list.map(modelEntryText) }
    switch answer {
    case let .state(s):
        return modelStateText(s)
    case let .differenceEmpty(date, seq):
        return "differenceEmpty date=\(date) seq=\(seq)"
    case let .differenceTooLong(pts):
        return "differenceTooLong pts=\(pts)"
    case let .difference(newMessages, otherUpdates, state):
        return ServerModelCanonical.lines("difference", messages(newMessages) + otherUpdates.map(modelUpdateText) + [modelStateText(state)])
    case let .differenceSlice(newMessages, otherUpdates, intermediateState):
        return ServerModelCanonical.lines("differenceSlice", messages(newMessages) + otherUpdates.map(modelUpdateText) + [modelStateText(intermediateState)])
    case let .channelDifferenceEmpty(pts):
        return "channelDifferenceEmpty pts=\(pts)"
    case let .channelDifferenceTooLong(dialog, list):
        return ServerModelCanonical.lines("channelDifferenceTooLong", [modelDialogText(dialog)] + messages(list))
    case let .channelDifference(pts, isFinal, newMessages, otherUpdates):
        return ServerModelCanonical.lines("channelDifference pts=\(pts) final=\(isFinal ? 1 : 0)", messages(newMessages) + otherUpdates.map(modelUpdateText))
    case let .messages(list):
        return ServerModelCanonical.lines("messages", entries(list))
    case let .messagesSlice(count, offsetIdOffset, list):
        return ServerModelCanonical.lines("messagesSlice count=\(count) offset=\(offsetIdOffset)", entries(list))
    case let .channelMessages(pts, count, offsetIdOffset, list):
        return ServerModelCanonical.lines("channelMessages pts=\(pts) count=\(count) offset=\(ServerModelCanonical.optional(offsetIdOffset))", entries(list))
    case let .dialogs(dialogs, tops):
        return ServerModelCanonical.lines("dialogs", dialogs.map(modelDialogText) + tops.map(modelTopText))
    case let .dialogsSlice(count, dialogs, tops):
        return ServerModelCanonical.lines("dialogsSlice count=\(count)", dialogs.map(modelDialogText) + tops.map(modelTopText))
    case let .peerDialogs(dialogs, tops, state):
        return ServerModelCanonical.lines("peerDialogs", dialogs.map(modelDialogText) + tops.map(modelTopText) + [modelStateText(state)])
    case let .forumTopics(count, pts, topics, list):
        return ServerModelCanonical.lines("forumTopics count=\(count) pts=\(pts)", topics.map(modelForumTopicText) + messages(list))
    case let .savedDialogs(dialogs, list):
        return ServerModelCanonical.lines("savedDialogs", dialogs.map(modelSavedDialogText) + messages(list))
    case let .savedDialogsSlice(count, dialogs, list):
        return ServerModelCanonical.lines("savedDialogsSlice count=\(count)", dialogs.map(modelSavedDialogText) + messages(list))
    case let .affectedMessages(pts, ptsCount):
        return "affectedMessages pts=\(pts) count=\(ptsCount)"
    case let .bool(value):
        return "bool \(value ? 1 : 0)"
    case let .affectedHistory(pts, ptsCount, offset):
        return "affectedHistory pts=\(pts) count=\(ptsCount) offset=\(offset)"
    case let .boxedUpdates(updates):
        return ServerModelCanonical.lines("updates", updates.map(modelUpdateText))
    }
}

/// The model's folder entry as text (M6b); nil is `none`.
func canonicalModelFolderEntry(_ entry: SyncModelFolderEntry?) -> String {
    guard let entry else {
        return "none"
    }
    return ServerModelCanonical.folders(entry.peers.map { (modelPeerText($0.peer), Int64($0.folderId)) }, pts: Int64(entry.pts), ptsCount: Int64(entry.ptsCount))
}

/// The model's outbox copies (M6b).
func canonicalModelOutbox(_ copies: SyncModelOutboxCopies) -> String {
    return ServerModelCanonical.outbox(pinned: copies.pinned.map(modelPeerText), archived: copies.archived.map(modelPeerText), drafts: copies.drafts.map { (modelPeerText($0.chat), $0.text) })
}

/// The model's read entry as text (M6a); nil is `none`.
func canonicalModelReadEntry(_ entry: SyncModelReadEntry?) -> String {
    guard let entry else {
        return "none"
    }
    return ServerModelCanonical.readEntry(peer: modelPeerText(entry.chat), outbox: entry.outbox, maxId: Int64(entry.maxId), pts: Int64(entry.pts), ptsCount: Int64(entry.ptsCount))
}

/// The model's read marks (M6a), in its chats' order.
func canonicalModelReadMarks(_ marks: [SyncModelReadMarks]) -> String {
    return marks.map { ServerModelCanonical.readMarks(peer: modelPeerText($0.chat), inbox: Int64($0.readInbox), outbox: Int64($0.readOutbox), markedUnread: $0.markedUnread) }.joined(separator: "\n")
}

private func modelServerMessageText(_ m: SyncModelMessage) -> String {
    return ServerModelCanonical.serverMessage(chat: modelPeerText(m.chat), id: Int64(m.id), author: m.author.map(Int64.init), outgoing: m.outgoing, date: Int64(m.date), editDate: m.editDate.map(Int64.init), topic: m.topic.map(Int64.init), createsTopic: m.createsTopic, savedPeer: m.savedPeer.map(Int64.init))
}

/// The model's log entry as text; nil is `none`.
func canonicalModelEntry(_ entry: SyncModelLogEntry?) -> String {
    guard let entry else {
        return "none"
    }
    switch entry.event {
    case let .newMessage(m):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) new \(modelServerMessageText(m))"
    case let .edit(m):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) edit \(modelServerMessageText(m))"
    case let .delete(chat, ids):
        return "entry pts=\(entry.pts) count=\(entry.ptsCount) delete \(modelPeerText(chat)) [\(ids.map { "\($0)" }.joined(separator: ","))]"
    }
}

/// The model's summary as text.
func canonicalModelSummary(_ summary: SyncModelSummary) -> String {
    let channels = summary.channels.map { "\($0.channelId):\($0.pts):\($0.delivered)" }
    return "pts=\(summary.pts) qts=\(summary.qts) seq=\(summary.seq) date=\(summary.date) hold=\(summary.holdsClock ? 1 : 0) channels=[\(channels.joined(separator: ","))]"
}

/// The model's messages of `chat`, ascending ids.
func canonicalModelMessages(_ messages: [SyncModelMessage]) -> String {
    return messages.map(modelServerMessageText).joined(separator: "\n")
}

/// The model's topics of a forum (M5c), ascending ids.
func canonicalModelTopics(_ topics: [SyncModelTopic]) -> String {
    return topics.sorted(by: { $0.id < $1.id }).map { t in
        ServerModelCanonical.serverTopic(id: Int64(t.id), date: Int64(t.date), closed: t.closed, hidden: t.hidden, pinned: t.pinned, maxId: Int64(t.maxId), read: Int64(t.read))
    }.joined(separator: "\n")
}

// MARK: - The reset's write (M8a)

/// Which of the reset's writes a store is read back as (`Model/ResetWrite.lean`, `ResetWriteDifferentialTests`).
enum ResetWriteForm {
    /// Everything a first launch writes into an empty store: the whole state, every stored message, every channel state.
    case firstLaunch
    /// What the account reset writes whatever the store held: the stored pts and the page's channels' pts.
    case accountReset
    /// The account reset over a store the model was handed (`accountResetWriteOver`): the stored pts, and for each listed
    /// chat its chat-list top, its holes to it and every id it stores, for each listed channel its pts and invalidated pts.
    case accountResetOverStore
}

extension ServerModelCanonical {
    /// A chat as the model's lines name it: `u<id>`, `g<id>` (a basic group), `c<id>`.
    static func peerName(_ peerId: PeerId) -> String {
        let id = peerId.id._internalGetInt64Value()
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return "u\(id)"
        case Namespaces.Peer.CloudGroup:
            return "g\(id)"
        case Namespaces.Peer.CloudChannel:
            return "c\(id)"
        default:
            return "?\(peerId.toInt64())"
        }
    }

    /// A stored message's date and edit date; nil for a history-clear service message, which the model (as the truth
    /// server's oracle) counts as absent.
    static func storedMessage(_ message: Message) -> String? {
        for media in message.media {
            if let action = media as? TelegramMediaAction, case .historyCleared = action.action {
                return nil
            }
        }
        let editDate = message.attributes.compactMap { ($0 as? EditedMessageAttribute)?.date }.first
        return "\(message.timestamp) \(ServerModelCanonical.optional(editDate))"
    }

    /// The ids from 1 to `top` among `holes`, as ranges `a-b` joined by commas; `none` when there are none.
    static func holesUpTo(_ holes: IndexSet, top: Int32) -> String {
        guard top >= 1 else {
            return "none"
        }
        let within = holes.intersection(IndexSet(integersIn: 1 ... Int(top)))
        if within.isEmpty {
            return "none"
        }
        return within.rangeView.map { "\($0.lowerBound)-\($0.upperBound - 1)" }.joined(separator: ",")
    }

    /// `ids` within `1 ... n` as `ResetWrite.lean`'s `idRuns` prints them: runs `a-b` (`a` alone), comma-separated.
    static func idRuns(_ ids: IndexSet, n: Int32) -> String {
        guard n >= 1 else {
            return ""
        }
        let within = ids.intersection(IndexSet(integersIn: 1 ... Int(n)))
        return within.rangeView.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound - 1)" }.joined(separator: ",")
    }

    /// The finer store's `history` lines (`RChat.historyLine`, phase C4b.3a) read from Postbox: for each of `chats`, its
    /// stored ids, its history anchor and the ids its main history's holes cover, over `1 ... n`. Reading a chat's holes
    /// seeds a chat never touched with a hole over its whole history, as the model's default history is. Without `full`,
    /// the holes only (the account reset's form).
    static func historyLines(transaction: Transaction, chats: [TruthPeer], n: Int32, full: Bool) -> [String] {
        let namespace = Namespaces.Message.Cloud
        return chats.map { chat -> String in
            let peerId = chat.peerId
            var stored = IndexSet()
            for id in transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... n, limit: Int(n)) {
                stored.insert(Int(id.id))
            }
            let anchor: String
            if case let .id(id)? = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
                anchor = "\(id)"
            } else {
                anchor = "-"
            }
            let holes = transaction.getHoles(peerId: peerId, namespace: namespace)
            if !full {
                return "history \(ServerModelCanonical.peerName(peerId)) main=\(idRuns(holes, n: n))"
            }
            return "history \(ServerModelCanonical.peerName(peerId)) stored=\(idRuns(stored, n: n)) anchor=\(anchor) main=\(idRuns(holes, n: n))"
        }
    }

    /// The store read back as the model prints the reset's write (`firstLaunchWrite`, `accountResetWrite`), one fact
    /// per line, compared as sets. `chats` are the world's (the first launch's form lists every message stored in them).
    /// The page's chats are the ones the root list includes: each one's `top` (its chat-list index's message and what is
    /// stored there) and `hole` (its holes from 1 to that top). Holes are read only for them: a read initializes a chat
    /// never touched with a hole over its whole history.
    static func store(transaction: Transaction, chats: [TruthPeer], form: ResetWriteForm) -> [String] {
        var lines: [String] = []
        let state = (transaction.getState() as? AuthorizedAccountState)?.state
        switch form {
        case .firstLaunch:
            lines.append(state.map { "state \($0.pts) \($0.qts) \($0.date) \($0.seq)" } ?? "state -")
            for chat in chats {
                transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                    if let stored = ServerModelCanonical.storedMessage(message) {
                        lines.append("message \(ServerModelCanonical.peerName(message.id.peerId)) \(message.id.id) \(stored)")
                    }
                    return true
                })
                if case .channel = chat, let channelState = transaction.getPeerChatState(chat.peerId) as? ChannelState {
                    lines.append("channel \(ServerModelCanonical.peerName(chat.peerId)) \(channelState.pts) \(ServerModelCanonical.optional(channelState.invalidatedPts))")
                }
            }
        case .accountReset, .accountResetOverStore:
            lines.append("pts \(ServerModelCanonical.optional(state?.pts))")
        }
        for peerId in transaction.chatListGetAllPeerIds() {
            let groupId = transaction.getPeerChatListInclusion(peerId).groupId
            guard groupId == .root || groupId == Namespaces.PeerGroup.archive else {
                continue
            }
            let name = ServerModelCanonical.peerName(peerId)
            lines.append("\(groupId == .root ? "included" : "archived") \(name)")
            if form == .accountReset, let channelState = transaction.getPeerChatState(peerId) as? ChannelState {
                lines.append("channel \(name) \(channelState.pts)")
            }
            if let top = transaction.getPeerChatListIndex(peerId)?.1.messageIndex.id.id {
                if form == .accountResetOverStore, let channelState = transaction.getPeerChatState(peerId) as? ChannelState {
                    lines.append("channel \(name) \(channelState.pts) \(ServerModelCanonical.optional(channelState.invalidatedPts))")
                }
                let stored = transaction.getMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: top)).flatMap(ServerModelCanonical.storedMessage) ?? "-"
                lines.append("top \(name) \(top) \(stored)")
                lines.append("hole \(name) \(ServerModelCanonical.holesUpTo(transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud), top: top))")
                if form == .accountResetOverStore {
                    var ids: [Int32] = []
                    transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                        if ServerModelCanonical.storedMessage(message) != nil {
                            ids.append(message.id.id)
                        }
                        return true
                    })
                    lines.append("stored \(name) \(ids.sorted().map { "\($0)" }.joined(separator: ","))")
                }
            }
        }
        // The root list's pins, in order (M8b: the reset's page lists every pinned chat first).
        let pinned = transaction.getPinnedItemIds(groupId: .root).map { item -> String in
            switch item {
            case let .peer(peerId):
                return ServerModelCanonical.peerName(peerId)
            }
        }
        lines.append("pinned \(pinned.joined(separator: " "))")
        for hole in transaction.allChatListHoles(groupId: .root) {
            if hole.index == MessageIndex.absoluteUpperBound() {
                lines.append("listhole top")
            } else {
                lines.append("listhole \(ServerModelCanonical.peerName(hole.index.id.peerId)) \(hole.index.id.id) \(hole.index.timestamp)")
            }
        }
        // The archive's holes: the reset puts one at its top (`ResetState.swift`: peer 0, id 1, `Int32.max - 1`).
        for hole in transaction.allChatListHoles(groupId: Namespaces.PeerGroup.archive) {
            if hole.index.id.peerId.namespace == Namespaces.Peer.Empty && hole.index.id.id == 1 && hole.index.timestamp == Int32.max - 1 {
                lines.append("archivehole top")
            } else {
                lines.append("archivehole \(ServerModelCanonical.peerName(hole.index.id.peerId)) \(hole.index.id.id) \(hole.index.timestamp)")
            }
        }
        return lines
    }
}
