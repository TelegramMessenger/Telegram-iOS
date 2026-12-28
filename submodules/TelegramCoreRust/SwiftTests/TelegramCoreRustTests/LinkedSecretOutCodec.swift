#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func shapeHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func shapeData(_ hex: String) -> Data {
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func shapeDecoder(_ hex: String) -> PostboxDecoder {
    PostboxDecoder(buffer: MemoryBuffer(data: shapeData(hex)))
}

private func shapeRecord(_ value: PostboxCoding) -> String {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return shapeHex(encoder.makeData())
}

private func shapeValues<T: PostboxCoding>(_ records: [String], _ make: (PostboxDecoder) -> T) -> [T] {
    records.map { make(shapeDecoder($0)) }
}

private func shapeCompared<T: PostboxCoding & Equatable>(_ values: [T]) -> [String: Any] {
    [
        "records": values.map { shapeRecord($0) },
        "equal": values.map { left in values.map { left == $0 } }
    ]
}

private func shapeJson<T: Encodable>(_ value: T) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return String(data: try encoder.encode(value), encoding: .utf8)!
}

private func shapeSerialized(_ value: Api.InputEncryptedFile) -> String {
    let buffer = Buffer()
    value.serialize(buffer, true)
    return shapeHex(buffer.makeData())
}

private func shapePeer(_ peer: TelegramSecretChat) -> [Any] {
    [
        shapeRecord(peer),
        peer.associatedPeerId.map { $0.toInt64() as Any } ?? NSNull(),
        peer.notificationSettingsPeerId.map { $0.toInt64() as Any } ?? NSNull(),
        peer.associatedPeerControlsNotifications,
        peer.associatedPeerOverridesIdentity,
        peer.associatedMediaIds == nil,
        peer.timeoutAttribute == nil,
        peer.indexName == .title(title: "", addressNames: [])
    ]
}

func observeLinkedSecretOutCodec(_ input: [String: Any]) throws -> Any {
    let type = input["type"] as! String
    let records = input["records"] as? [String] ?? []
    switch type {
    case "inputFile":
        return try records.map { record -> Any in
            guard let parsed = Api.parse(Buffer(data: shapeData(record))) as? Api.InputEncryptedFile else {
                throw CocoaError(.coderReadCorrupt)
            }
            guard let reference = SecretChatOutgoingFileReference(parsed) else {
                return NSNull()
            }
            return ["record": shapeRecord(reference), "request": shapeSerialized(reference.apiInputFile)]
        }
    case "encryptedFile":
        return try records.map { record -> Any in
            guard let parsed = Api.parse(Buffer(data: shapeData(record))) as? Api.EncryptedFile else {
                throw CocoaError(.coderReadCorrupt)
            }
            return SecretChatFileReference(parsed).map { shapeRecord($0) as Any } ?? NSNull()
        }
    case "serverFile":
        return shapeValues(records) { SecretChatFileReference(decoder: $0) }.map { shapeRecord($0) }
    case "outgoingFile":
        return try shapeValues(records) { SecretChatOutgoingFile(decoder: $0) }.map { file -> Any in
            ["record": shapeRecord(file), "json": try shapeJson(file)]
        }
    case "json":
        return try (input["values"] as! [String]).map { value -> Any in
            let file = try JSONDecoder().decode(SecretChatOutgoingFile.self, from: value.data(using: .utf8)!)
            return ["record": shapeRecord(file), "json": try shapeJson(file)]
        }
    case "key":
        let values = shapeValues(records) { SecretFileEncryptionKey(decoder: $0) }
        var result = shapeCompared(values)
        result["valid"] = values.map { $0.hasValidLength }
        return result
    case "sha1":
        let values = shapeValues(records) { SecretChatKeySha1Fingerprint(decoder: $0) }
        var result = shapeCompared(values)
        result["data"] = values.map { shapeHex($0.data()) }
        result["rebuilt"] = values.map { SecretChatKeySha1Fingerprint(k0: $0.k0, k1: $0.k1, k2: $0.k2) == $0 }
        return result
    case "sha256":
        let values = shapeValues(records) { SecretChatKeySha256Fingerprint(decoder: $0) }
        var result = shapeCompared(values)
        result["data"] = values.map { shapeHex($0.data()) }
        result["rebuilt"] = values.map { SecretChatKeySha256Fingerprint(k0: $0.k0, k1: $0.k1, k2: $0.k2, k3: $0.k3) == $0 }
        return result
    case "fingerprint":
        return shapeCompared(shapeValues(records) { SecretChatKeyFingerprint(decoder: $0) })
    case "handshake":
        return shapeCompared(shapeValues(records) { SecretChatHandshakeState(decoder: $0) })
    case "embedded":
        return shapeCompared(shapeValues(records) { SecretChatEmbeddedState(decoder: $0) })
    case "rekey":
        return shapeCompared(shapeValues(records) { SecretChatRekeySessionState(decoder: $0) })
    case "secretKey":
        return shapeCompared(shapeValues(records) { SecretChatKey(decoder: $0) })
    case "state":
        let values = shapeValues(records) { SecretChatState(decoder: $0) }
        var result = shapeCompared(values)
        let chatStates: [PeerChatState] = values
        result["sameChatState"] = chatStates.map { left in chatStates.map { left.equals($0) } }
        return result
    case "peer":
        let values = shapeValues(records) { TelegramSecretChat(decoder: $0) }
        let other = TelegramUser(id: values[0].id, accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        return [
            "peers": values.map { shapePeer($0) },
            "equal": values.map { left in values.map { left.isEqual($0) } },
            "equalsUser": values[0].isEqual(other),
            "handshake": shapeRecord(values[0].withUpdatedEmbeddedState(.handshake)),
            "timed": shapeRecord(values[0].withUpdatedMessageAutoremoveTimeout(30)),
            "untimed": shapeRecord(values[0].withUpdatedMessageAutoremoveTimeout(nil))
        ]
    case "cached":
        let values = shapeValues(records) { CachedSecretChatData(decoder: $0) }
        return [
            "records": values.map { shapeRecord($0) },
            "equal": values.map { left in values.map { left.isEqual(to: $0) } },
            "equalsOther": values[0].isEqual(to: CachedUserData()),
            "references": values.map { [$0.peerIds.count, $0.messageIds.count, $0.associatedHistoryMessageId == nil ? 0 : 1] },
            "updated": shapeRecord(values[0].withUpdatedPeerStatusSettings(PeerStatusSettings(flags: [.canBlock], managingBot: nil)))
        ]
    case "settings":
        let stored = records.map { record -> Any in
            guard let value = PreferencesEntry(data: shapeData(record)).get(SecretChatSettings.self) else {
                return NSNull()
            }
            return [value.acceptOnThisDevice, shapeHex(PreferencesEntry(value)!.data)] as [Any]
        }
        return ["stored": stored, "default": shapeHex(PreferencesEntry(SecretChatSettings.defaultSettings)!.data)]
    default:
        initializeAccountManagement()
        let values = shapeValues(records) { SecretChatOutgoingOperation(decoder: $0) }
        return try values.map { operation -> Any in
            guard case let .sendStandaloneMessage(layer, contents) = operation.contents else {
                throw CocoaError(.coderReadCorrupt)
            }
            let decoded = SecretChatOutgoingOperation(decoder: shapeDecoder(shapeRecord(operation)))
            guard case let .sendStandaloneMessage(_, again) = decoded.contents else {
                throw CocoaError(.coderReadCorrupt)
            }
            return [layer.rawValue, operation.mutable, operation.delivered, [contents, again].map { value -> [Any] in
                [
                    value.id,
                    value.text,
                    value.attributes.map { shapeRecord($0) },
                    value.media.map { shapeRecord($0) as Any } ?? NSNull(),
                    value.file.map { shapeRecord($0) as Any } ?? NSNull()
                ]
            }]
        }
    }
}
#endif
