import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


public enum JoinLinkInfoError {
    case generic
    case flood
}

public enum JoinLinkError {
    case generic
    case tooMuchJoined
    case tooMuchUsers
    case requestSent
    case flood
}

public enum JoinChatWebViewResult {
    case approved
    case declined
    case queued
    case webView(url: String)
}

extension JoinChatWebViewResult {
    init(apiResult: Api.JoinChatBotResult) {
        switch apiResult {
        case .joinChatBotResultApproved:
            self = .approved
        case .joinChatBotResultDeclined:
            self = .declined
        case .joinChatBotResultQueued:
            self = .queued
        case let .joinChatBotResultWebView(data):
            self = .webView(url: data.url)
        }
    }
}

public struct JoinChatWebView {
    public let botPeer: EnginePeer
    public let url: String?
    public let queryId: Int64
    public let peerId: EnginePeer.Id?

    public init(botPeer: EnginePeer, url: String?, queryId: Int64, peerId: EnginePeer.Id?) {
        self.botPeer = botPeer
        self.url = url
        self.queryId = queryId
        self.peerId = peerId
    }
}

public struct JoinChatWebViewDecision {
    public let peerId: EnginePeer.Id
    public let queryId: Int64
    public let result: JoinChatWebViewResult

    public init(peerId: EnginePeer.Id, queryId: Int64, result: JoinChatWebViewResult) {
        self.peerId = peerId
        self.queryId = queryId
        self.result = result
    }
}

public enum JoinLinkResult {
    case joined(EnginePeer?)
    case webView(JoinChatWebView)
}

enum InternalJoinLinkResult {
    case joined(PeerId?)
    case webView(JoinChatWebView)
}

func apiUpdatesGroups(_ updates: Api.Updates) -> [Api.Chat] {
    switch updates {
        case let .updates(updatesData):
            let chats = updatesData.chats
            return chats
        case let .updatesCombined(updatesCombinedData):
            let chats = updatesCombinedData.chats
            return chats
        default:
            return []
    }
}

public enum ExternalJoiningChatState {
    public struct Invite: Equatable {
        public struct Flags: Equatable, Codable {
            public let isChannel: Bool
            public let isBroadcast: Bool
            public let isPublic: Bool
            public let isMegagroup: Bool
            public let requestNeeded: Bool
            public let isVerified: Bool
            public let isScam: Bool
            public let isFake: Bool
            public let canRefulfillSubscription: Bool
        }
        
        public let flags: Flags
        public let title: String
        public let about: String?
        public let photoRepresentation: TelegramMediaImageRepresentation?
        public let participantsCount: Int32
        public let participants: [EnginePeer]?
        public let nameColor: PeerNameColor?
        public let subscriptionPricing: StarsSubscriptionPricing?
        public let subscriptionFormId: Int64?
        public let verification: PeerVerification?
    }
    
    case invite(Invite)
    case alreadyJoined(EnginePeer)
    case invalidHash
    case peek(EnginePeer, Int32)
}

func _internal_joinChatInteractively(with hash: String, account: Account) -> Signal<InternalJoinLinkResult, JoinLinkError> {
    return account.network.request(Api.functions.messages.importChatInvite(hash: hash), automaticFloodWait: false)
    |> mapError { error -> JoinLinkError in
        switch error.errorDescription {
            case "CHANNELS_TOO_MUCH":
                return .tooMuchJoined
            case "USERS_TOO_MUCH":
                return .tooMuchUsers
            case "INVITE_REQUEST_SENT":
                return .requestSent
            default:
                if error.errorDescription.hasPrefix("FLOOD_WAIT") {
                    return .flood
                } else {
                    return .generic
                }
        }
    }
    |> mapToSignal { result -> Signal<InternalJoinLinkResult, JoinLinkError> in
        switch result {
        case let .chatInviteJoinResultOk(data):
            let updates = data.updates
            account.stateManager.addUpdates(updates)
            if let peerId = apiUpdatesGroups(updates).first?.peerId {
                return account.postbox.multiplePeersView([peerId])
                |> castError(JoinLinkError.self)
                |> filter { view in
                    return view.peers[peerId] != nil
                }
                |> take(1)
                |> map { _ in
                    return .joined(peerId)
                }
                |> timeout(5.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(.joined(nil)) |> castError(JoinLinkError.self))
            }
            return .single(.joined(nil))
        case let .chatInviteJoinResultWebView(data):
            let botPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(data.botId))
            return account.postbox.transaction { transaction -> Signal<InternalJoinLinkResult, JoinLinkError> in
                updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(users: data.users))
                guard let botPeer = transaction.getPeer(botPeerId) else {
                    return .fail(.generic)
                }
                return .single(.webView(JoinChatWebView(botPeer: EnginePeer(botPeer), url: nil, queryId: data.queryId, peerId: nil)))
            }
            |> castError(JoinLinkError.self)
            |> switchToLatest
        }
    }
}

func _internal_joinLinkInformation(_ hash: String, account: Account) -> Signal<ExternalJoiningChatState, JoinLinkInfoError> {
    let accountPeerId = account.peerId
    return account.network.request(Api.functions.messages.checkChatInvite(hash: hash), automaticFloodWait: false)
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.ChatInvite?, JoinLinkInfoError> in
        if error.errorDescription.hasPrefix("FLOOD_WAIT") {
            return .fail(.flood)
        } else {
            return .single(nil)
        }
    }
    |> mapToSignal { result -> Signal<ExternalJoiningChatState, JoinLinkInfoError> in
        if let result = result {
            switch result {
                case let .chatInvite(chatInviteData):
                    let (apiFlags, title, about, invitePhoto, participantsCount, participants, nameColor, subscriptionPricing, subscriptionFormId, verification) = (chatInviteData.flags, chatInviteData.title, chatInviteData.about, chatInviteData.photo, chatInviteData.participantsCount, chatInviteData.participants, chatInviteData.color, chatInviteData.subscriptionPricing, chatInviteData.subscriptionFormId, chatInviteData.botVerification)
                    let photo = telegramMediaImageFromApiPhoto(invitePhoto).flatMap({ smallestImageRepresentation($0.representations) })
                    let flags: ExternalJoiningChatState.Invite.Flags = .init(isChannel: (apiFlags & (1 << 0)) != 0, isBroadcast: (apiFlags & (1 << 1)) != 0, isPublic: (apiFlags & (1 << 2)) != 0, isMegagroup: (apiFlags & (1 << 3)) != 0, requestNeeded: (apiFlags & (1 << 6)) != 0, isVerified: (apiFlags & (1 << 7)) != 0, isScam: (apiFlags & (1 << 8)) != 0, isFake: (apiFlags & (1 << 9)) != 0, canRefulfillSubscription: (apiFlags & (1 << 11)) != 0)
                    return .single(.invite(ExternalJoiningChatState.Invite(flags: flags, title: title, about: about, photoRepresentation: photo, participantsCount: participantsCount, participants: participants?.map({ EnginePeer(TelegramUser(user: $0)) }), nameColor: PeerNameColor(rawValue: nameColor), subscriptionPricing: subscriptionPricing.flatMap { StarsSubscriptionPricing(apiStarsSubscriptionPricing: $0) }, subscriptionFormId: subscriptionFormId, verification: verification.flatMap { PeerVerification(apiBotVerification: $0) })))
                case let .chatInviteAlready(chatInviteAlreadyData):
                    let chat = chatInviteAlreadyData.chat
                    if let peer = parseTelegramGroupOrChannel(chat: chat) {
                        return account.postbox.transaction({ (transaction) -> ExternalJoiningChatState in
                            let parsedPeers = AccumulatedPeers(transaction: transaction, chats: [chat], users: [])
                            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                            return .alreadyJoined(EnginePeer(peer))
                        })
                        |> castError(JoinLinkInfoError.self)
                    }
                    return .single(.invalidHash)
                case let .chatInvitePeek(chatInvitePeekData):
                    let (chat, expires) = (chatInvitePeekData.chat, chatInvitePeekData.expires)
                    if let peer = parseTelegramGroupOrChannel(chat: chat) {
                        return account.postbox.transaction({ (transaction) -> ExternalJoiningChatState in
                            let parsedPeers = AccumulatedPeers(transaction: transaction, chats: [chat], users: [])
                            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                            
                            return .peek(EnginePeer(peer), expires)
                        })
                        |> castError(JoinLinkInfoError.self)
                    }
                    return .single(.invalidHash)
            }
        } else {
            return .single(.invalidHash)
        }
    }
}

public final class JoinCallLinkInformation {
    public let reference: InternalGroupCallReference
    public let id: Int64
    public let accessHash: Int64
    public let inviter: EnginePeer?
    public let members: [EnginePeer]
    public let totalMemberCount: Int
    
    public init(reference: InternalGroupCallReference, id: Int64, accessHash: Int64, inviter: EnginePeer?, members: [EnginePeer], totalMemberCount: Int) {
        self.reference = reference
        self.id = id
        self.accessHash = accessHash
        self.inviter = inviter
        self.members = members
        self.totalMemberCount = totalMemberCount
    }
}

func _internal_joinCallLinkInformation(_ hash: String, account: Account) -> Signal<JoinCallLinkInformation, JoinLinkInfoError> {
    return _internal_getCurrentGroupCall(account: account, reference: .link(slug: hash))
    |> mapError { error -> JoinLinkInfoError in
        switch error {
        case .generic:
            return .generic
        }
    }
    |> mapToSignal { call -> Signal<JoinCallLinkInformation, JoinLinkInfoError> in
        guard let call = call else {
            return .fail(.generic)
        }
        var members: [EnginePeer] = []
        for participant in call.topParticipants {
            if let peer = participant.peer {
                members.append(peer)
            }
        }
        return .single(JoinCallLinkInformation(reference: .link(slug: hash), id: call.info.id, accessHash: call.info.accessHash, inviter: nil, members: members, totalMemberCount: call.info.participantCount))
    }
}

public enum JoinCallLinkInfoError {
    case generic
    case flood
    case doesNotExist
}

func _internal_joinCallInvitationInformation(account: Account, messageId: MessageId) -> Signal<JoinCallLinkInformation, JoinCallLinkInfoError> {
    return _internal_getCurrentGroupCall(account: account, reference: .message(id: messageId))
    |> mapError { error -> JoinCallLinkInfoError in
        switch error {
        case .generic:
            return .generic
        }
    }
    |> mapToSignal { call -> Signal<JoinCallLinkInformation, JoinCallLinkInfoError> in
        guard let call else {
            return .fail(.doesNotExist)
        }
        var members: [EnginePeer] = []
        for participant in call.topParticipants {
            if let peer = participant.peer, peer.id != account.peerId {
                members.append(peer)
            }
        }
        return .single(JoinCallLinkInformation(reference: .message(id: messageId), id: call.info.id, accessHash: call.info.accessHash, inviter: nil, members: members, totalMemberCount: call.info.participantCount))
    }
}
