import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi


func _internal_clearCloudDraftsInteractively(postbox: Postbox, network: Network, accountPeerId: PeerId, retryFetch: Bool) -> Signal<Bool, NoError> {
    let request = network.request(Api.functions.messages.getAllDrafts())
    let drafts: Signal<Api.Updates?, NoError>
    if retryFetch {
        drafts = request |> retryRequest |> map(Optional.init)
    } else {
        drafts = request |> map(Optional.init) |> `catch` { _ in .single(nil) }
    }
    return drafts
    |> mapToSignal { updates -> Signal<Bool, NoError> in
        guard let updates = updates else { return .single(false) }
        return postbox.transaction { transaction -> Signal<Bool, NoError> in
            struct Key: Hashable {
                var peerId: PeerId
                var threadId: Int64?
            }
            var keys = Set<Key>()
            switch updates {
                case let .updates(updatesData):
                    let (updates, users, chats) = (updatesData.updates, updatesData.users, updatesData.chats)
                    let parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)

                    for update in updates {
                        switch update {
                            case let .updateDraftMessage(updateDraftMessageData):
                                let (peer, topMsgId, savedPeerId) = (updateDraftMessageData.peer, updateDraftMessageData.topMsgId, updateDraftMessageData.savedPeerId)
                                var threadId: Int64?
                                if let savedPeerId {
                                    threadId = savedPeerId.peerId.toInt64()
                                } else if let topMsgId {
                                    threadId = Int64(topMsgId)
                                }
                                keys.insert(Key(peerId: peer.peerId, threadId: threadId))
                            default:
                                break
                        }
                    }
                    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                    
                    var signals: [Signal<Bool, NoError>] = []
                    for key in keys {
                        _internal_updateChatInputState(transaction: transaction, peerId: key.peerId, threadId: key.threadId,  inputState: nil)
                        
                        if let peer = transaction.getPeer(key.peerId), let inputPeer = apiInputPeer(peer) {
                            var topMsgId: Int32?
                            var monoforumPeerId: Api.InputPeer?
                            if let threadId = key.threadId {
                                if let channel = peer as? TelegramChannel, channel.flags.contains(.isMonoforum) {
                                    monoforumPeerId = transaction.getPeer(PeerId(threadId)).flatMap(apiInputPeer)
                                } else {
                                    topMsgId = Int32(clamping: threadId)
                                }
                            }
                            var flags: Int32 = 0
                            var replyTo: Api.InputReplyTo?
                            if let topMsgId {
                                flags |= (1 << 4)
                                
                                var innerFlags: Int32 = 0
                                innerFlags |= 1 << 0
                                replyTo = .inputReplyToMessage(.init(flags: innerFlags, replyToMsgId: 0, topMsgId: topMsgId, replyToPeerId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, monoforumPeerId: nil, todoItemId: nil, pollOption: nil, quoteRich: nil))
                            } else if let monoforumPeerId {
                                flags |= (1 << 4)
                                replyTo = .inputReplyToMonoForum(.init(monoforumPeerId: monoforumPeerId))
                            }
                            signals.append(network.request(Api.functions.messages.saveDraft(flags: flags, replyTo: replyTo, peer: inputPeer, message: "", entities: nil, media: nil, effect: nil, suggestedPost: nil, richMessage: nil))
                            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                                return .single(.boolFalse)
                            }
                            |> map { result in
                                if case .boolTrue = result { return true }
                                return false
                            })
                        } else {
                            signals.append(.single(false))
                        }
                    }
                    
                    return combineLatest(signals) |> map { !$0.contains(false) }
                default:
                    return .single(false)
            }
        } |> switchToLatest
    }
}
