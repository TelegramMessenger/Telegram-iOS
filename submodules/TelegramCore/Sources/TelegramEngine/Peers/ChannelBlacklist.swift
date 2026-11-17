import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

func _internal_updateChannelMemberBannedRights(account: Account, peerId: PeerId, memberId: PeerId, rights: TelegramChatBannedRights?) -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), NoError> {
    return updateChannelMemberBannedRights(postbox: account.postbox, accountPeerId: account.peerId, peerId: peerId, memberId: memberId, rights: rights, currentParticipant: _internal_fetchChannelParticipant(account: account, peerId: peerId, participantId: memberId), inputPeer: apiInputPeer, missingPeer: { .complete() }, send: { inputChannel, inputPeer, apiRights in
        return account.network.request(Api.functions.channels.editBanned(channel: inputChannel, participant: inputPeer, bannedRights: apiRights))
        |> retryRequest
        |> map(Optional.init)
    }, addUpdates: { updates in
        account.stateManager.addUpdates(updates)
    })
}

/// Removing a member from a supergroup's members list (issue #266): unlike the ban screens' `editBanned`, a member
/// stored without an access hash is named with hash 0 (`removedMemberInputPeer`), and a refusal fails the removal
/// instead of being retried, so the list can bring the row back and say so.
func _internal_removeChannelMember(account: Account, peerId: PeerId, memberId: PeerId, rights: TelegramChatBannedRights) -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), RemovePeerMemberError> {
    return removeChannelMember(postbox: account.postbox, accountPeerId: account.peerId, peerId: peerId, memberId: memberId, rights: rights, currentParticipant: _internal_fetchChannelParticipant(account: account, peerId: peerId, participantId: memberId), sendEditBanned: { inputChannel, inputPeer, apiRights in
        return account.network.request(Api.functions.channels.editBanned(channel: inputChannel, participant: inputPeer, bannedRights: apiRights))
    }, addUpdates: { updates in
        account.stateManager.addUpdates(updates)
    })
}

func removeChannelMember(postbox: Postbox, accountPeerId: PeerId, peerId: PeerId, memberId: PeerId, rights: TelegramChatBannedRights, currentParticipant: Signal<ChannelParticipant?, NoError>, sendEditBanned: @escaping (Api.InputChannel, Api.InputPeer, Api.ChatBannedRights) -> Signal<Api.Updates, MTRpcError>, addUpdates: @escaping (Api.Updates) -> Void) -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), RemovePeerMemberError> {
    return updateChannelMemberBannedRights(postbox: postbox, accountPeerId: accountPeerId, peerId: peerId, memberId: memberId, rights: rights, currentParticipant: currentParticipant, inputPeer: { memberPeer in
        if apiInputPeer(memberPeer) == nil, memberPeer is TelegramUser {
            Logger.shared.log("RemovePeerMember", "\(memberId) has no access hash: editBanned with hash 0")
        }
        return removedMemberInputPeer(memberPeer)
    }, missingPeer: {
        Logger.shared.log("RemovePeerMember", "no request: \(peerId) is not a known channel or \(memberId) not a known member")
        return .fail(.generic)
    }, send: { inputChannel, inputPeer, apiRights in
        return sendEditBanned(inputChannel, inputPeer, apiRights)
        |> map(Optional.init)
        |> `catch` { error -> Signal<Api.Updates?, RemovePeerMemberError> in
            Logger.shared.log("RemovePeerMember", "editBanned \(memberId) in \(peerId) failed: \(error.errorCode) \(error.errorDescription ?? "")")
            switch removeMemberFailureOutcome(error) {
            case .alreadyRemoved:
                return .single(nil)
            case .failed:
                return .fail(.generic)
            }
        }
    }, addUpdates: addUpdates)
}

/// `channels.editBanned` and the local bookkeeping after it. `inputPeer` names the member, `missingPeer` answers when
/// the channel, the account or the member is unknown, `send` sends the request (nil: nothing to apply, the member is
/// already out).
private func updateChannelMemberBannedRights<E>(postbox: Postbox, accountPeerId: PeerId, peerId: PeerId, memberId: PeerId, rights: TelegramChatBannedRights?, currentParticipant: Signal<ChannelParticipant?, NoError>, inputPeer: @escaping (Peer) -> Api.InputPeer?, missingPeer: @escaping () -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), E>, send: @escaping (Api.InputChannel, Api.InputPeer, Api.ChatBannedRights) -> Signal<Api.Updates?, E>, addUpdates: @escaping (Api.Updates) -> Void) -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), E> {
    return currentParticipant
    |> castError(E.self)
    |> mapToSignal { currentParticipant -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), E> in
        return postbox.transaction { transaction -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), E> in
            if let peer = transaction.getPeer(peerId), let inputChannel = apiInputChannel(peer), let _ = transaction.getPeer(accountPeerId), let memberPeer = transaction.getPeer(memberId), let inputPeer = inputPeer(memberPeer) {
                let updatedParticipant: ChannelParticipant
                if let currentParticipant = currentParticipant, case let .member(_, invitedAt, _, currentBanInfo, _, subscriptionUntilDate) = currentParticipant {
                    let banInfo: ChannelParticipantBannedInfo?
                    if let rights = rights, !rights.flags.isEmpty {
                        banInfo = ChannelParticipantBannedInfo(rights: rights, restrictedBy: currentBanInfo?.restrictedBy ?? accountPeerId, timestamp: currentBanInfo?.timestamp ?? Int32(Date().timeIntervalSince1970), isMember: currentBanInfo?.isMember ?? true)
                    } else {
                        banInfo = nil
                    }
                    updatedParticipant = ChannelParticipant.member(id: memberId, invitedAt: invitedAt, adminInfo: nil, banInfo: banInfo, rank: nil, subscriptionUntilDate: subscriptionUntilDate)
                } else {
                    let banInfo: ChannelParticipantBannedInfo?
                    if let rights = rights, !rights.flags.isEmpty {
                        banInfo = ChannelParticipantBannedInfo(rights: rights, restrictedBy: accountPeerId, timestamp: Int32(Date().timeIntervalSince1970), isMember: false)
                    } else {
                        banInfo = nil
                    }
                    updatedParticipant = ChannelParticipant.member(id: memberId, invitedAt: Int32(Date().timeIntervalSince1970), adminInfo: nil, banInfo: banInfo, rank: nil, subscriptionUntilDate: nil)
                }

                let apiRights: Api.ChatBannedRights
                if let rights = rights, !rights.flags.isEmpty {
                    apiRights = rights.apiBannedRights
                } else {
                    apiRights = .chatBannedRights(.init(flags: 0, untilDate: 0))
                }
                
                return send(inputChannel, inputPeer, apiRights)
                |> mapToSignal { result -> Signal<(ChannelParticipant?, RenderedChannelParticipant?, Bool), E> in
                    if let result {
                        addUpdates(result)
                    }
                    
                    var wasKicked = false
                    var wasBanned = false
                    var wasMember = false
                    var wasAdmin = false
                    if let currentParticipant = currentParticipant {
                        switch currentParticipant {
                            case .creator:
                                break
                            case let .member(_, _, adminInfo, banInfo, _, _):
                                if let _ = adminInfo {
                                    wasAdmin = true
                                }
                                if let banInfo = banInfo, !banInfo.rights.flags.isEmpty {
                                    if banInfo.rights.flags.contains(.banReadMessages) {
                                        wasKicked = true
                                    } else {
                                        wasBanned = true
                                        wasMember = true
                                    }
                                } else {
                                    wasMember = true
                                }
                        }
                    }
                    
                    var isKicked = false
                    var isBanned = false
                    if let rights = rights, !rights.flags.isEmpty {
                        if rights.flags.contains(.banReadMessages) {
                            isKicked = true
                        } else {
                            isBanned = true
                        }
                    }
                    
                    let isMember = !wasKicked && !isKicked
                    
                    return postbox.transaction { transaction -> (ChannelParticipant?, RenderedChannelParticipant?, Bool) in
                        transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, cachedData -> CachedPeerData? in
                            if let cachedData = cachedData as? CachedChannelData {
                                var updatedData = cachedData
                                if isKicked != wasKicked {
                                    if let kickedCount = updatedData.participantsSummary.kickedCount {
                                        updatedData = updatedData.withUpdatedParticipantsSummary(updatedData.participantsSummary.withUpdatedKickedCount(max(0, kickedCount + (isKicked ? 1 : -1))))
                                    }
                                }
                                
                                if isBanned != wasBanned {
                                    if let bannedCount = updatedData.participantsSummary.bannedCount {
                                        updatedData = updatedData.withUpdatedParticipantsSummary(updatedData.participantsSummary.withUpdatedBannedCount(max(0, bannedCount + (isBanned ? 1 : -1))))
                                    }
                                }
                                
                                if wasAdmin {
                                    if let adminCount = updatedData.participantsSummary.adminCount {
                                        updatedData = updatedData.withUpdatedParticipantsSummary(updatedData.participantsSummary.withUpdatedAdminCount(max(0, adminCount - 1)))
                                    }
                                }
                                
                                if isMember != wasMember {
                                    if let memberCount = updatedData.participantsSummary.memberCount {
                                        updatedData = updatedData.withUpdatedParticipantsSummary(updatedData.participantsSummary.withUpdatedMemberCount(max(0, memberCount + (isMember ? 1 : -1))))
                                    }
                                }
                                
                                if let memberPeer = memberPeer as? TelegramUser, let _ = memberPeer.botInfo {
                                    if isMember != wasMember {
                                        if isMember {
//                                            var updatedBotInfos = updatedData.botInfos
//                                            if updatedBotInfos.firstIndex(where: { $0.peerId == memberPeer.id }) == nil {
//                                                updatedBotInfos.append(CachedPeerBotInfo(peerId: memberPeer.id, botInfo: ))
//                                            }
//                                            updatedData = updatedData.withUpdatedBotInfos(updatedBotInfos)
                                        } else {
                                            let filteredBotInfos = updatedData.botInfos.filter { $0.peerId != memberPeer.id }
                                            updatedData = updatedData.withUpdatedBotInfos(filteredBotInfos)
                                        }
                                    }
                                }
                                
                                return updatedData
                            } else if let cachedData = cachedData as? CachedCommunityData {
                                var updatedData = cachedData
                                if isKicked != wasKicked {
                                    if let kickedCount = updatedData.kickedCount {
                                        updatedData = updatedData.withUpdatedKickedCount(max(0, kickedCount + (isKicked ? 1 : -1)))
                                    }
                                }

                                return updatedData
                            } else {
                                return cachedData
                            }
                        })
                        var peers: [EnginePeer.Id: EnginePeer] = [:]
                        var presences: [PeerId: PeerPresence] = [:]
                        peers[memberPeer.id] = EnginePeer(memberPeer)
                        if let presence = transaction.getPeerPresence(peerId: memberPeer.id) {
                            presences[memberPeer.id] = presence
                        }
                        if case let .member(_, _, _, maybeBanInfo, _, _) = updatedParticipant, let banInfo = maybeBanInfo {
                            if let peer = transaction.getPeer(banInfo.restrictedBy) {
                                peers[peer.id] = EnginePeer(peer)
                            }
                        }
                        
                        return (currentParticipant, RenderedChannelParticipant(participant: updatedParticipant, peer: EnginePeer(memberPeer), peers: peers, presences: presences), isMember)
                    }
                    |> castError(E.self)
                }
            } else {
                return missingPeer()
            }
        }
        |> castError(E.self)
        |> switchToLatest
    }
}

func _internal_updateDefaultChannelMemberBannedRights(account: Account, peerId: PeerId, rights: TelegramChatBannedRights) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Signal<Never, NoError> in
        guard let peer = transaction.getPeer(peerId), let inputPeer = apiInputPeer(peer), let _ = transaction.getPeer(account.peerId) else {
            return .complete()
        }
        return account.network.request(Api.functions.messages.editChatDefaultBannedRights(peer: inputPeer, bannedRights: rights.apiBannedRights))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Never, NoError> in
            guard let result = result else {
                return .complete()
            }
            account.stateManager.addUpdates(result)
            return account.postbox.transaction { transaction -> Void in
                guard let peer = transaction.getPeer(peerId) else {
                    return
                }
                if let peer = peer as? TelegramGroup {
                    updatePeersCustom(transaction: transaction, peers: [peer.updateDefaultBannedRights(rights, version: peer.version)], update: { _, updated in
                        return updated
                    })
                } else if let peer = peer as? TelegramChannel {
                    updatePeersCustom(transaction: transaction, peers: [peer.withUpdatedDefaultBannedRights(rights)], update: { _, updated in
                        return updated
                    })
                } else if let peer = peer as? TelegramCommunity {
                    updatePeersCustom(transaction: transaction, peers: [peer.withUpdatedDefaultBannedRights(rights)], update: { _, updated in
                        return updated
                    })
                }
            }
            |> ignoreValues
        }
    }
    |> switchToLatest
}

func _internal_updateChannelBoostsToUnlockRestrictions(account: Account, peerId: PeerId, boosts: Int32) -> Signal<Never, NoError> {
    return account.postbox.transaction { transaction -> Signal<Never, NoError> in
        guard let peer = transaction.getPeer(peerId), let inputChannel = apiInputChannel(peer) else {
            return .complete()
        }
        return account.network.request(Api.functions.channels.setBoostsToUnblockRestrictions(channel: inputChannel, boosts: boosts))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.Updates?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Never, NoError> in
            guard let result = result else {
                return .complete()
            }
            account.stateManager.addUpdates(result)
            return account.postbox.transaction { transaction -> Void in
                transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, cachedData in
                    if let cachedData = cachedData as? CachedChannelData {
                        return cachedData.withUpdatedBoostsToUnrestrict(boosts)
                    }
                    return cachedData
                })
            }
            |> ignoreValues
        }
    }
    |> switchToLatest
}
