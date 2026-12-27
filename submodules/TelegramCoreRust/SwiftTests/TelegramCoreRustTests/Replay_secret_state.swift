import Foundation
#if !STANDALONE_REPLAY
import Postbox
@testable import TelegramCore
#endif

func observeSecretState(_ input: [String: Any]) -> Any {
    if let bases = input["bases"] as? [[Int32]] {
        let layer = SecretChatLayerNegotiationState(activeLayer: .layer73, locallyRequestedLayer: nil, remotelyRequestedLayer: nil)
        let states = bases.map { SecretChatSequenceBasedLayerState(layerNegotiationState: layer, rekeyState: nil, baseIncomingOperationIndex: $0[0], baseOutgoingOperationIndex: $0[1], topProcessedCanonicalIncomingOperationIndex: nil) }
        return states.map { left in states.map { left == $0 } }
    }
    if let ids = input["sessions"] as? [String] {
        let first = MemoryBuffer(data: Data([1]))
        let second = MemoryBuffer(data: Data([2]))
        let v1 = SecretChatEncryptionConfig(g: 1, p: first, version: 1)
        let v2 = SecretChatEncryptionConfig(g: 1, p: first, version: 2)
        let options: [SecretChatRekeySessionData] = [
            .requesting, .accepting, .requested(a: first, config: v1), .requested(a: first, config: v2),
            .requested(a: second, config: v1), .accepted(key: first, keyFingerprint: 4),
            .accepted(key: first, keyFingerprint: 5), .accepted(key: second, keyFingerprint: 4)
        ]
        let sessions = ids.flatMap { id in options.map { SecretChatRekeySessionState(id: Int64(id)!, data: $0) } }
        let handshake: [SecretChatHandshakeState] = [.accepting, .requested(g: 1, p: first, a: second), .requested(g: 2, p: first, a: second), .requested(g: 1, p: first, a: second)]
        return ["handshake": handshake.map { a in handshake.map { a == $0 } }, "sessions": sessions.map { a in sessions.map { a == $0 } }]
    }
    if let rows = input["keys"] as? [[Any]] {
        func key(_ row: [Any]) -> SecretChatKey {
            let validity = (row[1] as? Int32).map { SecretChatKeyValidity.sequenceBasedIndexRange(fromCanonicalIndex: $0) } ?? .indefinite
            return SecretChatKey(fingerprint: Int64(row[0] as! String)!, key: MemoryBuffer(data: Data([1, 2])), validity: validity, useCount: row[2] as! Int32)
        }
        let original = SecretChatKeychain(keys: rows.map(key))
        let target = Int64(input["target"] as! String)!
        let updated = original.withUpdatedKey(fingerprint: target) { current in
            if let replacement = input["replace"] as? [Any] {
                return key(replacement)
            }
            return input["increment"] as? Bool == true ? current?.withIncrementedUseCount() : nil
        }
        let chosen: [Any] = (input["indices"] as! [Int32]).map { index in
            updated.latestKey(validForSequenceBasedCanonicalIndex: index).map { String($0.fingerprint) } as Any? ?? NSNull()
        }
        let counts = updated.keys.map { $0.useCount }
        let ids = updated.keys.map { String($0.fingerprint) }
        let previous: Any = original.key(fingerprint: target)?.useCount as Any? ?? NSNull()
        let fallback: Any = updated.indefinitelyValidKey().map { String($0.fingerprint) } as Any? ?? NSNull()
        return ["before": previous, "ids": ids, "counts": counts, "selected": chosen, "fallback": fallback, "same": updated == original] as [String: Any]
    }
    guard let active = SecretChatSequenceBasedLayer(rawValue: input["layer"] as! Int32) else {
        return ["unsupported": true]
    }
    let base = SecretChatLayerNegotiationState(activeLayer: active, locallyRequestedLayer: input["local"] as? Int32, remotelyRequestedLayer: input["remote"] as? Int32)
    let state = SecretChatSequenceBasedLayerState(layerNegotiationState: base, rekeyState: nil, baseIncomingOperationIndex: input["in"] as! Int32, baseOutgoingOperationIndex: input["out"] as! Int32, topProcessedCanonicalIncomingOperationIndex: input["top"] as? Int32)
    var next = state
    if let edit = input["edit"] as? [String: Any] {
        var layer = base
        if let raw = edit["layer"] as? Int32 { layer = layer.withUpdatedActiveLayer(SecretChatSequenceBasedLayer(rawValue: raw)!) }
        if edit["local"] != nil { layer = layer.withUpdatedLocallyRequestedLayer(edit["local"] as? Int32) }
        if edit["remote"] != nil { layer = layer.withUpdatedRemotelyRequestedLayer(edit["remote"] as? Int32) }
        next = next.withUpdatedLayerNegotiationState(layer)
        if edit["top"] != nil { next = next.withUpdatedTopProcessedCanonicalIncomingOperationIndex(edit["top"] as? Int32) }
        if let id = edit["session"] as? String {
            next = next.withUpdatedRekeyState(.init(id: Int64(id)!, data: .requesting))
        }
    }
    let layer = next.layerNegotiationState
    let positions: [[Int32]] = (input["indices"] as! [Int32]).map { index in
        let outgoing = next.canonicalOutgoingOperationIndex(index)
        return [next.canonicalIncomingOperationIndex(index), outgoing, next.outgoingOperationIndexFromCanonicalOperationIndex(outgoing)]
    }
    let fields: [Any] = [layer.activeLayer.secretChatLayer.rawValue, layer.locallyRequestedLayer as Any? ?? NSNull(), layer.remotelyRequestedLayer as Any? ?? NSNull(), next.topProcessedCanonicalIncomingOperationIndex as Any? ?? NSNull(), next.rekeyState.map { String($0.id) } as Any? ?? NSNull()]
    let phases: [SecretChatEmbeddedState] = [.terminated, .handshake(.accepting), .basicLayer, .sequenceBasedLayer(state), .sequenceBasedLayer(next)]
    let peers = phases.map { $0.peerState.rawValue }
    let equal = phases.map { left in phases.map { right in left == right } }
    return ["indices": positions, "fields": fields, "peerStates": peers, "same": state == next, "equal": equal] as [String: Any]
}
