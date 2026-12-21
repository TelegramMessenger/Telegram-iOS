import Foundation
import Postbox
import NetworkPrimitives

import EncryptionProvider

private let keyUseCountThreshold: Int32 = 100

/// What to do with the peer's `decryptedMessageActionRequestKey` received while our own request is out and unanswered
/// (queued or sent, not yet accepted): concurrent re-keying (core.telegram.org/api/end-to-end/pfs, "Concurrent
/// Re-Keying"). The instance with the larger `exchange_id`, compared as a signed 64-bit integer, survives; the smaller
/// is abandoned without an explicit `decryptedMessageActionAbortKey`, and equal ids abandon both. The other side does
/// the mirror image, as tdlib does (`SecretChatActor::on_inbound_action(decryptedMessageActionRequestKey &)`).
///
/// Until 2026-12-04 this client kept the smaller instance and sent an AbortKey for its own larger one. Against a client
/// following the spec that stalled re-keying for good (each side kept its own request) or, with tdlib, ended the chat:
/// tdlib takes an AbortKey for the request it has just accepted as a fatal error.
enum SecretChatConcurrentRekeyResolution: Equatable {
    /// Ours is larger: the received request is dropped and ours goes on. The peer accepts ours.
    case keepOwn
    /// Ours is smaller: ours is dropped and the received one is accepted. The peer drops ours.
    case acceptReceived
    /// The ids are equal (2^-64): both are dropped.
    case abandonBoth
}

func secretChatConcurrentRekeyResolution(ownExchangeId: Int64, receivedExchangeId: Int64) -> SecretChatConcurrentRekeyResolution {
    if ownExchangeId > receivedExchangeId {
        return .keepOwn
    } else if ownExchangeId < receivedExchangeId {
        return .acceptReceived
    } else {
        return .abandonBoth
    }
}

func secretChatInitiateRekeySessionIfNeeded(transaction: Transaction, peerId: PeerId, state: SecretChatState) -> SecretChatState {
    switch state.embeddedState {
        case let .sequenceBasedLayer(sequenceState):
            if let _ = sequenceState.rekeyState {
                return state
            }
            let tagLocalIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
            let canonicalIndex = sequenceState.canonicalOutgoingOperationIndex(tagLocalIndex)
            if let key = state.keychain.latestKey(validForSequenceBasedCanonicalIndex: canonicalIndex), key.useCount >= keyUseCountThreshold {
                let sessionId = Int64.random(in: Int64.min ... Int64.max)
                let aBytes = malloc(256)!
                let _ = SecRandomCopyBytes(nil, 256, aBytes.assumingMemoryBound(to: UInt8.self))
                let a = MemoryBuffer(memory: aBytes, capacity: 256, length: 256, freeWhenDone: true)
                
                transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsRequestKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: sessionId, a: a), mutable: true, delivered: false))
                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(SecretChatRekeySessionState(id: sessionId, data: .requesting))))
            }
        default:
            break
    }
    return state
}

func secretChatAdvanceRekeySessionIfNeeded(encryptionProvider: EncryptionProvider, transaction: Transaction, peerId: PeerId, state: SecretChatState, action: SecretChatRekeyServiceAction) -> SecretChatState {
    switch state.embeddedState {
    case let .sequenceBasedLayer(sequenceState):
        switch action {
        case let .pfsAbortSession(rekeySessionId):
            if let rekeySession = sequenceState.rekeyState, rekeySession.id == rekeySessionId {
                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil)))
            }
        case let .pfsAcceptKey(rekeySessionId, gB, remoteKeyFingerprint):
            if let rekeySession = sequenceState.rekeyState, rekeySession.id == rekeySessionId {
                switch rekeySession.data {
                    case let .requested(a, config):
                        //var gValue: Int32 = config.g.byteSwapped
                        let p = config.p.makeData()
                        
                        let aData = a.makeData()
                        if !MTCheckIsSafeGAOrB(encryptionProvider, gB.makeData(), p) {
                            return state.withUpdatedEmbeddedState(.terminated)
                        }
                        
                        var key = MTExp(encryptionProvider, gB.makeData(), aData, p)!
                        
                        if key.count > 256 {
                            key.count = 256
                        } else  {
                            while key.count < 256 {
                                key.insert(0, at: 0)
                            }
                        }
                        
                        let keyHash = MTSha1(key)
                        
                        var keyFingerprint: Int64 = 0
                        keyHash.withUnsafeBytes { rawBytes -> Void in
                            let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)

                            memcpy(&keyFingerprint, bytes.advanced(by: keyHash.count - 8), 8)
                        }
                        
                        if remoteKeyFingerprint != keyFingerprint {
                            Logger.shared.log("SecretChat", "peerId \(peerId) rekey session \(rekeySession.id) key fingerprint mismatch, aborting session")
                            transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsAbortSession(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id), mutable: true, delivered: false))
                            return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil)))
                        }
                        
                        transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsCommitKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id, keyFingerprint: keyFingerprint), mutable: true, delivered: false))
                        
                        let keyValidityOperationIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
                        let keyValidityOperationCanonicalIndex = sequenceState.canonicalOutgoingOperationIndex(keyValidityOperationIndex)
                        
                        return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil))).withUpdatedKeychain(state.keychain.withUpdatedKey(fingerprint: keyFingerprint, { _ in
                            return SecretChatKey(fingerprint: keyFingerprint, key: MemoryBuffer(data: key), validity: .sequenceBasedIndexRange(fromCanonicalIndex: keyValidityOperationCanonicalIndex), useCount: 0)
                        }))
                    default:
                        assertionFailure()
                        break
                }
            }
        case let .pfsCommitKey(rekeySessionId, keyFingerprint):
            if let rekeySession = sequenceState.rekeyState, rekeySession.id == rekeySessionId {
                if case let .accepted(key, localKeyFingerprint) = rekeySession.data, keyFingerprint == localKeyFingerprint {
                    let keyValidityOperationIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: peerId, tag: OperationLogTags.SecretOutgoing)
                    let keyValidityOperationCanonicalIndex = sequenceState.canonicalOutgoingOperationIndex(keyValidityOperationIndex)
                    
                    let updatedState = state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil))).withUpdatedKeychain(state.keychain.withUpdatedKey(fingerprint: keyFingerprint, { _ in
                        return SecretChatKey(fingerprint: keyFingerprint, key: key, validity: .sequenceBasedIndexRange(fromCanonicalIndex: keyValidityOperationCanonicalIndex), useCount: 0)
                    }))
                    
                    transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .noop(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max)), mutable: true, delivered: false))
                    
                    return updatedState
                } else {
                    assertionFailure()
                }
            } else {
                assertionFailure()
            }
        case let .pfsRequestKey(rekeySessionId, gA):
            if let rekeySession = sequenceState.rekeyState {
                switch rekeySession.data {
                    case .requesting, .requested:
                        // Both sides asked at once: the larger exchange_id goes on, with no AbortKey sent either way.
                        // A request of ours still queued goes out ahead of anything sent from here on, so the peer sees
                        // it and drops it in turn.
                        switch secretChatConcurrentRekeyResolution(ownExchangeId: rekeySession.id, receivedExchangeId: rekeySessionId) {
                            case .keepOwn:
                                Logger.shared.log("SecretChat", "peerId \(peerId) concurrent rekey: keeping own session \(rekeySession.id), dropping received \(rekeySessionId)")
                                return state
                            case .abandonBoth:
                                Logger.shared.log("SecretChat", "peerId \(peerId) concurrent rekey: equal session ids \(rekeySessionId), dropping both")
                                return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(nil)))
                            case .acceptReceived:
                                Logger.shared.log("SecretChat", "peerId \(peerId) concurrent rekey: dropping own session \(rekeySession.id), accepting received \(rekeySessionId)")
                        }
                    case .accepting, .accepted:
                        break
                }
            }
            
            let bBytes = malloc(256)!
            let _ = SecRandomCopyBytes(nil, 256, bBytes.assumingMemoryBound(to: UInt8.self))
            let b = MemoryBuffer(memory: bBytes, capacity: 256, length: 256, freeWhenDone: true)
            
            let rekeySession = SecretChatRekeySessionState(id: rekeySessionId, data: .accepting)
            
            transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .pfsAcceptKey(layer: sequenceState.layerNegotiationState.activeLayer, actionGloballyUniqueId: Int64.random(in: Int64.min ... Int64.max), rekeySessionId: rekeySession.id, gA: gA, b: b), mutable: true, delivered: false))
            return state.withUpdatedEmbeddedState(.sequenceBasedLayer(sequenceState.withUpdatedRekeyState(rekeySession)))
        }
    default:
        break
    }
    return state
}
