import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

public struct ForumTopicsPage {
    public struct Offset: Equatable {
        public let date: Int32
        public let messageId: Int32
        public let topicId: Int32

        public init(date: Int32, messageId: Int32, topicId: Int32) {
            self.date = date
            self.messageId = messageId
            self.topicId = topicId
        }
    }

    public struct Topic {
        public let id: Int64
        public let info: EngineMessageHistoryThread.Info
        public let creationDate: Int32
        public let topMessageId: EngineMessage.Id
        public let isClosed: Bool
    }

    public let topics: [Topic]
    public let totalCount: Int
    public let topIconEmojiIds: [Int64]?
    public let orderByCreationDate: Bool
    public let nextOffset: Offset?
}

public enum RequestForumTopicsError: Error, Equatable {
    case invalidPeer
    case botForumFilterNotSupported
    case generic
}

extension Api.messages.ForumTopics {
    var payload: (flags: Int32, count: Int32, topics: [Api.ForumTopic], messages: [Api.Message], chats: [Api.Chat], users: [Api.User], pts: Int32, topIcons: [Int64]?) {
        switch self {
        case let .forumTopics(data):
            return (data.flags, data.count, data.topics, data.messages, data.chats, data.users, data.pts, data.topIcons)
        case let .forumTopicsLegacy(data):
            return (data.flags, data.count, data.topics, data.messages, data.chats, data.users, data.pts, nil)
        }
    }
}

func forumTopicsPageRequest(peer: Api.InputPeer, query: String?, iconEmojiId: Int64?, isClosed: Bool?, offset: ForumTopicsPage.Offset?, limit: Int32) -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.messages.ForumTopics>) {
    var flags: Int32 = 0
    if query != nil {
        flags |= 1 << 0
    }
    if iconEmojiId != nil {
        flags |= 1 << 1
    }
    if isClosed != nil {
        flags |= 1 << 2
    }
    return Api.functions.messages.getForumTopics(
        flags: flags,
        peer: peer,
        q: query,
        iconEmojiId: iconEmojiId,
        closed: isClosed.map { $0 ? .boolTrue : .boolFalse },
        offsetDate: offset?.date ?? 0,
        offsetId: offset?.messageId ?? 0,
        offsetTopic: offset?.topicId ?? 0,
        limit: limit
    )
}

func forumTopicsPage(result: Api.messages.ForumTopics, accountPeerId: PeerId, peerId: PeerId, offset: ForumTopicsPage.Offset?) -> ForumTopicsPage {
    let payload = result.payload
    let orderByCreationDate = (payload.flags & (1 << 0)) != 0
    let topics = payload.topics.compactMap { topic -> ForumTopicsPage.Topic? in
        guard case let .forumTopic(data) = topic else {
            return nil
        }
        return ForumTopicsPage.Topic(
            id: Int64(data.id),
            info: EngineMessageHistoryThread.Info(title: data.title, icon: data.iconEmojiId == 0 ? nil : data.iconEmojiId, iconColor: data.iconColor),
            creationDate: data.date,
            topMessageId: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: data.topMessage),
            isClosed: (data.flags & (1 << 2)) != 0
        )
    }

    let nextOffset = topics.last.flatMap { last -> ForumTopicsPage.Offset? in
        var date = last.creationDate
        if !orderByCreationDate {
            for message in payload.messages {
                guard let stored = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: true),
                      case let .Id(messageId) = stored.id, messageId == last.topMessageId else {
                    continue
                }
                date = max(date, stored.timestamp)
            }
        }
        let next = ForumTopicsPage.Offset(date: date, messageId: last.topMessageId.id, topicId: Int32(clamping: last.id))
        return next == offset ? nil : next
    }

    return ForumTopicsPage(topics: topics, totalCount: Int(payload.count), topIconEmojiIds: payload.topIcons, orderByCreationDate: orderByCreationDate, nextOffset: nextOffset)
}

func _internal_requestForumTopicsPage(account: Account, peerId: EnginePeer.Id, query: String?, iconEmojiId: Int64?, isClosed: Bool?, offset: ForumTopicsPage.Offset?, limit: Int32) -> Signal<ForumTopicsPage, RequestForumTopicsError> {
    return account.postbox.transaction { transaction -> Result<Api.InputPeer, RequestForumTopicsError> in
        let peer = transaction.getPeer(peerId)
        if let user = peer as? TelegramUser, user.botInfo?.flags.contains(.hasForum) == true {
            return .failure(.botForumFilterNotSupported)
        }
        guard let channel = peer as? TelegramChannel, case .group = channel.info,
              channel.flags.contains(.isForum), !channel.flags.contains(.isMonoforum),
              let inputPeer = apiInputPeer(channel) else {
            return .failure(.invalidPeer)
        }
        return .success(inputPeer)
    }
    |> castError(RequestForumTopicsError.self)
    |> mapToSignal { peer -> Signal<ForumTopicsPage, RequestForumTopicsError> in
        switch peer {
        case let .success(inputPeer):
            return account.network.request(forumTopicsPageRequest(peer: inputPeer, query: query, iconEmojiId: iconEmojiId, isClosed: isClosed, offset: offset, limit: limit), automaticFloodWait: false)
            |> mapError { error -> RequestForumTopicsError in
                return error.errorDescription == "BOT_FORUM_FILTER_NOT_SUPPORTED" ? .botForumFilterNotSupported : .generic
            }
            |> map { result in
                return forumTopicsPage(result: result, accountPeerId: account.peerId, peerId: peerId, offset: offset)
            }
        case let .failure(error):
            return .fail(error)
        }
    }
}
