import Postbox
import SwiftSignalKit
internal import TelegramApi

public enum InviteUsersToBotError: Error, Equatable {
    case invalidUsers
    case tooManyUsers
    case notOwner
    case alreadyStarted
    case privacyRestricted
    case rateLimited
    case failed

    init(rpcError: String) {
        switch rpcError {
        case "BOT_INVITE_USERS_INVALID":
            self = .invalidUsers
        case "BOT_INVITE_TOO_MANY":
            self = .tooManyUsers
        case "BOT_INVITE_ALREADY_STARTED":
            self = .alreadyStarted
        case "BOT_INVALID", "BOT_OWNER_REQUIRED", "BOT_INVITE_NOT_OWNER", "USER_BOT_INVALID":
            self = .notOwner
        case "USER_PRIVACY_RESTRICTED":
            self = .privacyRestricted
        case "PEER_FLOOD":
            self = .rateLimited
        case _ where rpcError.hasPrefix("FLOOD_WAIT_") || rpcError.hasPrefix("FLOOD_PREMIUM_WAIT_"):
            self = .rateLimited
        default:
            self = .failed
        }
    }
}

public let botInviteRecipientLimit = 10

public func canInviteUsersToBot(_ peer: Peer?) -> Bool {
    guard let user = peer as? TelegramUser, !user.isDeleted else {
        return false
    }
    return user.botInfo?.flags.contains(.canEdit) == true
}

func inviteUsersToBot(
    botPeerId: PeerId,
    userPeerIds: [PeerId],
    accountPeerId: PeerId,
    loadPeers: @escaping ([PeerId]) -> Signal<[PeerId: Peer], NoError>,
    request: @escaping (Api.InputUser, [Api.InputUser]) -> Signal<Api.Bool, InviteUsersToBotError>
) -> Signal<Void, InviteUsersToBotError> {
    guard userPeerIds.count <= botInviteRecipientLimit else {
        return .fail(.tooManyUsers)
    }
    guard !userPeerIds.isEmpty, Set(userPeerIds).count == userPeerIds.count, userPeerIds.allSatisfy({
        $0.namespace == Namespaces.Peer.CloudUser && $0 != accountPeerId && $0 != botPeerId
    }) else {
        return .fail(.invalidUsers)
    }

    return loadPeers([botPeerId] + userPeerIds)
    |> take(1)
    |> castError(InviteUsersToBotError.self)
    |> mapToSignal { peers -> Signal<Void, InviteUsersToBotError> in
        guard let bot = peers[botPeerId], canInviteUsersToBot(bot), let inputBot = apiInputUser(bot) else {
            return .fail(.notOwner)
        }
        let users = userPeerIds.compactMap { id -> Api.InputUser? in
            guard let user = peers[id] as? TelegramUser, user.botInfo == nil, !user.isDeleted else {
                return nil
            }
            return apiInputUser(user)
        }
        guard users.count == userPeerIds.count else {
            return .fail(.invalidUsers)
        }
        return request(inputBot, users)
        |> mapToSignal { result -> Signal<Void, InviteUsersToBotError> in
            switch result {
            case .boolTrue:
                return .single(())
            case .boolFalse:
                return .fail(.failed)
            }
        }
    }
}

func _internal_inviteUsersToBot(account: Account, botPeerId: PeerId, userPeerIds: [PeerId]) -> Signal<Void, InviteUsersToBotError> {
    return inviteUsersToBot(botPeerId: botPeerId, userPeerIds: userPeerIds, accountPeerId: account.peerId, loadPeers: { peerIds in
        return account.postbox.transaction { transaction in
            return peerIds.reduce(into: [PeerId: Peer]()) { peers, id in
                peers[id] = transaction.getPeer(id)
            }
        }
    }, request: { bot, users in
        return account.network.request(
            Api.functions.messages.inviteUsersToBot(bot: bot, users: users),
            automaticFloodWait: false,
            failOnServerErrors: true
        )
        |> mapError { InviteUsersToBotError(rpcError: $0.errorDescription) }
    })
}
