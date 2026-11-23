import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

private enum EphemeralDeleteMessageRequest {
    case message(peer: Api.InputPeer, receiverId: Api.InputUser, id: Int32)
    case welcomeMessage(peer: Api.InputPeer, id: Int32)
}

func _internal_deleteMessagesInteractively(account: Account, messageIds: [MessageId], type: InteractiveMessagesDeletionType, deleteAllInGroup: Bool = false) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> [EphemeralDeleteMessageRequest] in
        var ephemeralRequests: [EphemeralDeleteMessageRequest] = []
        for messageId in messageIds where messageId.namespace == Namespaces.Message.EphemeralLocal || messageId.namespace == Namespaces.Message.WelcomeMessageCloud {
            guard let message = transaction.getMessage(messageId), let peer = transaction.getPeer(messageId.peerId), let inputPeer = apiInputPeer(peer), let attribute = message.attributes.first(where: { $0 is EphemeralMessageAttribute }) as? EphemeralMessageAttribute else {
                continue
            }

            if messageId.namespace == Namespaces.Message.WelcomeMessageCloud || attribute.isWelcomeTemplate {
                ephemeralRequests.append(.welcomeMessage(peer: inputPeer, id: messageId.id))
                continue
            }

            let receiverPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(attribute.receiverId))
            let inputUser: Api.InputUser?
            if receiverPeerId == account.peerId {
                inputUser = .inputUserSelf
            } else if let receiverPeer = transaction.getPeer(receiverPeerId) {
                inputUser = apiInputUser(receiverPeer)
            } else {
                inputUser = nil
            }

            if let inputUser {
                ephemeralRequests.append(.message(peer: inputPeer, receiverId: inputUser, id: messageId.id))
            }
        }

        deleteMessagesInteractively(transaction: transaction, stateManager: account.stateManager, postbox: account.postbox, messageIds: messageIds, type: type, removeIfPossiblyDelivered: true)
        return ephemeralRequests
    }
    |> mapToSignal { ephemeralRequests -> Signal<Void, NoError> in
        if ephemeralRequests.isEmpty {
            return .complete()
        }

        let signals = ephemeralRequests.map { request -> Signal<Void, NoError> in
            let signal: Signal<Api.Bool, MTRpcError>
            switch request {
            case let .message(peer, receiverId, id):
                signal = account.network.request(Api.functions.ephemeral.deleteMessage(flags: 1 << 0, peer: peer, receiverId: receiverId, id: id))
            case let .welcomeMessage(peer, id):
                signal = account.network.request(Api.functions.ephemeral.deleteWelcomeMessage(peer: peer, id: id))
            }
            return signal
            |> `catch` { _ -> Signal<Api.Bool, NoError> in
                return .single(.boolFalse)
            }
            |> map { _ -> Void in
            }
        }

        return combineLatest(signals)
        |> map { _ -> Void in
        }
    }
}
    
func deleteMessagesInteractively(transaction: Transaction, stateManager: AccountStateManager?, postbox: Postbox, messageIds initialMessageIds: [MessageId], type: InteractiveMessagesDeletionType, deleteAllInGroup: Bool = false, removeIfPossiblyDelivered: Bool) {
    var messageIds: [MessageAndThreadId] = []
    if deleteAllInGroup {
        var tempIds: [MessageId] = initialMessageIds
        for id in initialMessageIds {
            if let group = transaction.getMessageGroup(id) ?? transaction.getMessageForwardedGroup(id) {
                for message in group {
                    if !tempIds.contains(message.id) {
                        tempIds.append(message.id)
                    }
                }
            } else {
                tempIds.append(id)
            }
        }
        
        messageIds = tempIds.map { id in
            if id.namespace == Namespaces.Message.QuickReplyCloud {
                if let message = transaction.getMessage(id) {
                    return MessageAndThreadId(messageId: id, threadId: message.threadId)
                } else {
                    return MessageAndThreadId(messageId: id, threadId: nil)
                }
            } else {
                return MessageAndThreadId(messageId: id, threadId: nil)
            }
        }
    } else {
        messageIds = initialMessageIds.map { id in
            if id.namespace == Namespaces.Message.QuickReplyCloud {
                if let message = transaction.getMessage(id) {
                    return MessageAndThreadId(messageId: id, threadId: message.threadId)
                } else {
                    return MessageAndThreadId(messageId: id, threadId: nil)
                }
            } else {
                return MessageAndThreadId(messageId: id, threadId: nil)
            }
        }
    }
    
    // A sending copy kept for its Cloud id (`DeferredCloudIds.swift`) is the server's message by that id: the Cloud id is
    // deleted with it, on the server and here, so an answer still carrying it does not bring it back.
    for id in messageIds.map(\.messageId) {
        let referenceId = sentMessageReferenceId(transaction: transaction, messageId: id)
        if referenceId != id && !messageIds.contains(where: { $0.messageId == referenceId }) {
            messageIds.append(MessageAndThreadId(messageId: referenceId, threadId: nil))
        }
    }

    var uniqueIds: [Int64: PeerId] = [:]

    for (peerAndThreadId, peerMessageIds) in messagesIdsGroupedByPeerId(messageIds) {
        let peerId = peerAndThreadId.peerId
        let threadId = peerAndThreadId.threadId
        for id in peerMessageIds {
            if id.namespace == Namespaces.Message.EphemeralLocal || Namespaces.Message.allWelcomeMessages.contains(id.namespace) {
                continue
            }
            if let message = transaction.getMessage(id) {
                for attribute in message.attributes {
                    if let attribute = attribute as? OutgoingMessageInfoAttribute {
                        uniqueIds[attribute.uniqueId] = peerId
                    }
                }
            }
        }
        
        if peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.CloudUser {
            let remoteMessageIds = peerMessageIds.filter { id in
                if id.namespace == Namespaces.Message.Local || id.namespace == Namespaces.Message.ScheduledLocal || id.namespace == Namespaces.Message.QuickReplyLocal || id.namespace == Namespaces.Message.EphemeralLocal || Namespaces.Message.allWelcomeMessages.contains(id.namespace) {
                    return false
                }
                return true
            }
            if !remoteMessageIds.isEmpty {
                cloudChatAddRemoveMessagesOperation(transaction: transaction, peerId: peerId, threadId: threadId, messageIds: remoteMessageIds, type: CloudChatRemoveMessagesType(type))
            }
        } else if peerId.namespace == Namespaces.Peer.SecretChat {
            if let state = transaction.getPeerChatState(peerId) as? SecretChatState {
                var layer: SecretChatLayer?
                switch state.embeddedState {
                    case .terminated, .handshake:
                        break
                    case .basicLayer:
                        layer = .layer8
                    case let .sequenceBasedLayer(sequenceState):
                        layer = sequenceState.layerNegotiationState.activeLayer.secretChatLayer
                }
                if let layer = layer {
                    var globallyUniqueIds: [Int64] = []
                    for messageId in peerMessageIds {
                        if let message = transaction.getMessage(messageId), let globallyUniqueId = message.globallyUniqueId {
                            globallyUniqueIds.append(globallyUniqueId)
                        }
                    }
                    let updatedState = addSecretChatOutgoingOperation(transaction: transaction, peerId: peerId, operation: SecretChatOutgoingOperationContents.deleteMessages(layer: layer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), globallyUniqueIds: globallyUniqueIds), state: state)
                    if updatedState != state {
                        transaction.setPeerChatState(peerId, state: updatedState)
                    }
                }
            }
        }
    }
    _internal_deleteMessages(transaction: transaction, mediaBox: postbox.mediaBox, ids: messageIds.map(\.messageId))
    
    stateManager?.notifyDeletedMessages(messageIds: messageIds.map(\.messageId))
    
    if !uniqueIds.isEmpty && removeIfPossiblyDelivered {
        stateManager?.removePossiblyDeliveredMessages(uniqueIds: uniqueIds)
    }
}

func _internal_clearHistoryInRangeInteractively(postbox: Postbox, peerId: PeerId, threadId: Int64?, minTimestamp: Int32, maxTimestamp: Int32, type: InteractiveHistoryClearingType) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.CloudChannel {
            cloudChatAddClearHistoryOperation(transaction: transaction, peerId: peerId, threadId: threadId, explicitTopMessageId: nil, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, type: CloudChatClearHistoryType(type))
            if type == .scheduledMessages {
            } else {
                _internal_clearHistoryInRange(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peerId, threadId: threadId, minTimestamp: minTimestamp, maxTimestamp: maxTimestamp, namespaces: .not(Namespaces.Message.allNonRegular))
            }
        } else if peerId.namespace == Namespaces.Peer.SecretChat {
            /*_internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peerId, namespaces: .all)

            if let state = transaction.getPeerChatState(peerId) as? SecretChatState {
                var layer: SecretChatLayer?
                switch state.embeddedState {
                    case .terminated, .handshake:
                        break
                    case .basicLayer:
                        layer = .layer8
                    case let .sequenceBasedLayer(sequenceState):
                        layer = sequenceState.layerNegotiationState.activeLayer.secretChatLayer
                }

                if let layer = layer {
                    let updatedState = addSecretChatOutgoingOperation(transaction: transaction, peerId: peerId, operation: SecretChatOutgoingOperationContents.clearHistory(layer: layer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max)), state: state)
                    if updatedState != state {
                        transaction.setPeerChatState(peerId, state: updatedState)
                    }
                }
            }*/
        }
    }
}

func _internal_clearHistoryInteractively(postbox: Postbox, peerId: PeerId, threadId: Int64?, type: InteractiveHistoryClearingType) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup || peerId.namespace == Namespaces.Peer.CloudChannel {
            cloudChatAddClearHistoryOperation(transaction: transaction, peerId: peerId, threadId: threadId, explicitTopMessageId: nil, minTimestamp: nil, maxTimestamp: nil, type: CloudChatClearHistoryType(type))
            if type == .scheduledMessages {
                _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peerId, threadId: threadId, namespaces: .just(Namespaces.Message.allScheduled))
            } else {
                var topIndex: MessageIndex?
                if let topMessageId = transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud), let topMessage = transaction.getMessage(topMessageId) {
                    topIndex = topMessage.index
                }
            
                _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peerId, threadId: threadId, namespaces: .not(Namespaces.Message.allNonRegular))
                if threadId == nil, let topIndex = topIndex, topIndex.id.id >= 1 {
                    // The whole cleared range is recorded as recently deleted, as `removeMessagesInRange` records one
                    // (the owner's ruling on M6b's P2): the clear removes only what is stored, and a fill in flight
                    // can bring older messages never stored here, which must not be written under the cleared top.
                    // Nothing is left in the range to remove.
                    transaction.deleteMessagesInRange(peerId: peerId, namespace: Namespaces.Message.Cloud, minId: 1, maxId: topIndex.id.id, forEachMedia: nil)
                    // Nothing up to the cleared top is missing now: the anchor rises to it, so the cleared placeholder
                    // stored there, or the chat's next store above it, holes nothing below over the cleared history (an
                    // anchor below the account's own message, renamed in place, did).
                    raiseHistoryAnchor(transaction: transaction, peerId: peerId, to: topIndex.id.id)
                }
                if let cachedData = transaction.getPeerCachedData(peerId: peerId) as? CachedChannelData, let migrationReference = cachedData.migrationReference {
                    cloudChatAddClearHistoryOperation(transaction: transaction, peerId: migrationReference.maxMessageId.peerId, threadId: threadId, explicitTopMessageId: MessageId(peerId: migrationReference.maxMessageId.peerId, namespace: migrationReference.maxMessageId.namespace, id: migrationReference.maxMessageId.id + 1), minTimestamp: nil, maxTimestamp: nil, type: CloudChatClearHistoryType(type))
                    _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: migrationReference.maxMessageId.peerId, threadId: threadId, namespaces: .all)
                }
                if let topIndex = topIndex {
                    if peerId.namespace == Namespaces.Peer.CloudUser {
                        var addEmptyMessage = false
                        if threadId == nil {
                            addEmptyMessage = true
                        } else {
                            if transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Cloud) == nil {
                                addEmptyMessage = true
                            }
                        }
                        
                        if addEmptyMessage {
                            let _ = transaction.addMessages([StoreMessage(id: topIndex.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: topIndex.timestamp, flags: StoreMessageFlags(), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [TelegramMediaAction(action: .historyCleared)])], location: .Random)
                        }
                    } else {
                        updatePeerChatInclusionWithMinTimestamp(transaction: transaction, id: peerId, minTimestamp: topIndex.timestamp, forceRootGroupIfNotExists: false)
                    }
                }
            }
        } else if peerId.namespace == Namespaces.Peer.SecretChat {
            _internal_clearHistory(transaction: transaction, mediaBox: postbox.mediaBox, peerId: peerId, threadId: nil, namespaces: .all)
            
            if let state = transaction.getPeerChatState(peerId) as? SecretChatState {
                var layer: SecretChatLayer?
                switch state.embeddedState {
                    case .terminated, .handshake:
                        break
                    case .basicLayer:
                        layer = .layer8
                    case let .sequenceBasedLayer(sequenceState):
                        layer = sequenceState.layerNegotiationState.activeLayer.secretChatLayer
                }
                
                if let layer = layer {
                    let updatedState = addSecretChatOutgoingOperation(transaction: transaction, peerId: peerId, operation: SecretChatOutgoingOperationContents.clearHistory(layer: layer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max)), state: state)
                    if updatedState != state {
                        transaction.setPeerChatState(peerId, state: updatedState)
                    }
                }
            }
        }
    }
}

func _internal_clearAuthorHistory(account: Account, peerId: PeerId, memberId: PeerId) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Signal<Void, NoError> in
        if let peer = transaction.getPeer(peerId), let memberPeer = transaction.getPeer(memberId), let inputChannel = apiInputChannel(peer), let inputUser = apiInputPeer(memberPeer) {
            let signal = peer.isMonoForum ? .fail(true) : account.network.request(Api.functions.channels.deleteParticipantHistory(channel: inputChannel, participant: inputUser))
                |> map { result -> Api.messages.AffectedHistory? in
                    return result
                }
                |> `catch` { _ -> Signal<Api.messages.AffectedHistory?, Bool> in
                    return .fail(false)
                }
                |> mapToSignal { result -> Signal<Void, Bool> in
                    if let result = result {
                        switch result {
                        case let .affectedHistory(affectedHistoryData):
                            let (pts, ptsCount, offset) = (affectedHistoryData.pts, affectedHistoryData.ptsCount, affectedHistoryData.offset)
                            account.stateManager.addUpdateGroups([.updatePts(pts: pts, ptsCount: ptsCount)])
                            if offset == 0 {
                                return .fail(true)
                            } else {
                                return .complete()
                            }
                        }
                    } else {
                        return .fail(true)
                    }
            }
            return (signal
            |> restart)
            |> `catch` { success -> Signal<Void, NoError> in
                if success {
                    return account.postbox.transaction { transaction -> Void in
                        _internal_deleteAllMessagesWithAuthor(transaction: transaction, mediaBox: account.postbox.mediaBox, peerId: peerId, authorId: memberId, namespace: Namespaces.Message.Cloud)
                    }
                } else {
                    return .complete()
                }
            }
        } else {
            return .complete()
        }
    } |> switchToLatest
}
