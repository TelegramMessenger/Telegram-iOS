import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit


public enum RemovePeerMemberError {
    case generic
}

/// The user that `messages.deleteChatUser` names to remove a member. A member stored without an access hash (a
/// deleted account first seen as `userEmpty` or already deleted) is named with hash 0, as the Android client does,
/// rather than never asked for (issue #266). Only the removal paths use this: `apiInputUser` stays strict elsewhere.
func removedMemberInputUser(_ peer: Peer) -> Api.InputUser? {
    if let inputUser = apiInputUser(peer) {
        return inputUser
    }
    if let user = peer as? TelegramUser {
        return .inputUser(.init(userId: user.id.id._internalGetInt64Value(), accessHash: 0))
    }
    return nil
}

/// The participant that `channels.editBanned` names, with the same fallback as `removedMemberInputUser`.
func removedMemberInputPeer(_ peer: Peer) -> Api.InputPeer? {
    if let inputPeer = apiInputPeer(peer) {
        return inputPeer
    }
    if let user = peer as? TelegramUser {
        return .inputPeerUser(.init(userId: user.id.id._internalGetInt64Value(), accessHash: 0))
    }
    return nil
}

enum RemoveChatUserFailureOutcome: Equatable {
    /// The server no longer has the user in the group: the local list is stale and drops them.
    case alreadyRemoved
    case failed
}

func removeChatUserFailureOutcome(_ error: MTRpcError) -> RemoveChatUserFailureOutcome {
    if error.errorDescription == "USER_NOT_PARTICIPANT" {
        return .alreadyRemoved
    }
    return .failed
}

func _internal_removePeerMember(account: Account, peerId: PeerId, memberId: PeerId) -> Signal<Void, RemovePeerMemberError> {
    if peerId.namespace == Namespaces.Peer.CloudChannel {
        return _internal_updateChannelMemberBannedRights(account: account, peerId: peerId, memberId: memberId, rights: TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0))
        |> castError(RemovePeerMemberError.self)
        |> mapToSignal { _ -> Signal<Void, RemovePeerMemberError> in
            return .complete()
        }
    }

    return account.postbox.transaction { transaction -> Signal<Void, RemovePeerMemberError> in
        guard let group = transaction.getPeer(peerId) as? TelegramGroup, let memberPeer = transaction.getPeer(memberId), let inputUser = removedMemberInputUser(memberPeer) else {
            Logger.shared.log("RemovePeerMember", "no request: \(peerId) is not a known group or \(memberId) not a known user")
            return .fail(.generic)
        }
        if apiInputUser(memberPeer) == nil {
            Logger.shared.log("RemovePeerMember", "\(memberId) has no access hash: deleteChatUser with hash 0")
        }
        return account.network.request(Api.functions.messages.deleteChatUser(flags: 0, chatId: group.id.id._internalGetInt64Value(), userId: inputUser))
        |> map(Optional.init)
        |> `catch` { error -> Signal<Api.Updates?, RemovePeerMemberError> in
            Logger.shared.log("RemovePeerMember", "deleteChatUser \(memberId) from \(peerId) failed: \(error.errorCode) \(error.errorDescription ?? "")")
            switch removeChatUserFailureOutcome(error) {
            case .alreadyRemoved:
                return .single(nil)
            case .failed:
                return .fail(.generic)
            }
        }
        |> mapToSignal { result -> Signal<Void, RemovePeerMemberError> in
            if let result {
                account.stateManager.addUpdates(result)
            }

            return account.postbox.transaction { transaction -> Void in
                transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, cachedData -> CachedPeerData? in
                    if let cachedData = cachedData as? CachedGroupData, let participants = cachedData.participants {
                        var updatedData = cachedData
                        var updatedParticipants = participants.participants
                        for i in 0 ..< participants.participants.count {
                            if participants.participants[i].peerId == memberId {
                                updatedParticipants.remove(at: i)
                                break
                            }
                        }
                        updatedData = updatedData.withUpdatedParticipants(CachedGroupParticipants(participants: updatedParticipants, version: participants.version))

                        if let memberPeer = memberPeer as? TelegramUser, let _ = memberPeer.botInfo {
                            let filteredBotInfos = updatedData.botInfos.filter { $0.peerId != memberPeer.id }
                            updatedData = updatedData.withUpdatedBotInfos(filteredBotInfos)
                        }

                        return updatedData
                    } else {
                        return cachedData
                    }
                })
            }
            |> castError(RemovePeerMemberError.self)
        }
    }
    |> castError(RemovePeerMemberError.self)
    |> switchToLatest
}
