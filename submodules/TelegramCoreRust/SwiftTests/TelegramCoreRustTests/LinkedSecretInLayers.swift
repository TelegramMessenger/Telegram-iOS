#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class SecretInNumber: NSObject, MTBignum {
    var limbs: [UInt32] = []

    func trim() {
        while limbs.last == 0 { limbs.removeLast() }
    }
}

private func secretInCompare(_ a: [UInt32], _ b: [UInt32]) -> Int {
    if a.count != b.count { return a.count < b.count ? -1 : 1 }
    var i = a.count - 1
    while i >= 0 {
        if a[i] != b[i] { return a[i] < b[i] ? -1 : 1 }
        i -= 1
    }
    return 0
}

private func secretInSubtract(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: Int64 = 0
    for i in 0 ..< result.count {
        var value = Int64(result[i]) - borrow - (i < b.count ? Int64(b[i]) : 0)
        borrow = value < 0 ? 1 : 0
        if value < 0 { value += 1 << 32 }
        result[i] = UInt32(value)
    }
    while result.last == 0 { result.removeLast() }
    return result
}

private func secretInMultiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: a.count + b.count)
    for i in 0 ..< a.count {
        var carry: UInt64 = 0
        for j in 0 ..< b.count {
            let value = UInt64(a[i]) * UInt64(b[j]) + UInt64(result[i + j]) + carry
            result[i + j] = UInt32(truncatingIfNeeded: value)
            carry = value >> 32
        }
        result[i + b.count] = UInt32(truncatingIfNeeded: carry)
    }
    while result.last == 0 { result.removeLast() }
    return result
}

private func secretInDouble(_ a: inout [UInt32], adding bit: UInt32) {
    var carry = bit
    for i in 0 ..< a.count {
        let next = a[i] >> 31
        a[i] = (a[i] << 1) | carry
        carry = next
    }
    if carry != 0 { a.append(carry) }
}

private func secretInReduce(_ a: [UInt32], _ m: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    for index in stride(from: a.count * 32 - 1, through: 0, by: -1) {
        secretInDouble(&result, adding: (a[index / 32] >> UInt32(index % 32)) & 1)
        if secretInCompare(result, m) >= 0 { result = secretInSubtract(result, m) }
    }
    return result
}

private func secretInModularPower(_ base: [UInt32], _ exponent: [UInt32], _ m: [UInt32]) -> [UInt32] {
    var result: [UInt32] = [1]
    var power = secretInReduce(base, m)
    let bits = exponent.isEmpty ? 0 : (exponent.count - 1) * 32 + 32 - exponent[exponent.count - 1].leadingZeroBitCount
    let n = m.count
    var inverse: UInt32 = 1
    for _ in 0 ..< 31 { inverse = inverse &* (2 &- m[0] &* inverse) }
    let factor = 0 &- inverse
    var radix: [UInt32] = [UInt32](repeating: 0, count: 2 * n)
    radix.append(1)
    let square = secretInReduce(radix, m)
    var scratch = [UInt32](repeating: 0, count: n + 2)
    func multiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        for i in 0 ..< n + 2 { scratch[i] = 0 }
        scratch.withUnsafeMutableBufferPointer { t in
            a.withUnsafeBufferPointer { a in
                b.withUnsafeBufferPointer { b in
                    m.withUnsafeBufferPointer { m in
                        var i = 0
                        while i < n {
                            let ai = i < a.count ? UInt64(a[i]) : 0
                            var carry: UInt64 = 0
                            var j = 0
                            while j < n {
                                let value = UInt64(t[j]) &+ ai &* (j < b.count ? UInt64(b[j]) : 0) &+ carry
                                t[j] = UInt32(truncatingIfNeeded: value)
                                carry = value >> 32
                                j &+= 1
                            }
                            var value = UInt64(t[n]) &+ carry
                            t[n] = UInt32(truncatingIfNeeded: value)
                            t[n + 1] = UInt32(truncatingIfNeeded: value >> 32)
                            let u = UInt64(t[0] &* factor)
                            value = UInt64(t[0]) &+ u &* UInt64(m[0])
                            carry = value >> 32
                            j = 1
                            while j < n {
                                value = UInt64(t[j]) &+ u &* UInt64(m[j]) &+ carry
                                t[j - 1] = UInt32(truncatingIfNeeded: value)
                                carry = value >> 32
                                j &+= 1
                            }
                            value = UInt64(t[n]) &+ carry
                            t[n - 1] = UInt32(truncatingIfNeeded: value)
                            t[n] = t[n + 1] &+ UInt32(truncatingIfNeeded: value >> 32)
                            i &+= 1
                        }
                    }
                }
            }
        }
        var product = Array(scratch[0 ... n])
        while product.last == 0 { product.removeLast() }
        if secretInCompare(product, m) >= 0 { product = secretInSubtract(product, m) }
        return product
    }
    power = multiply(power, square)
    result = multiply(result, square)
    for index in 0 ..< bits {
        if (exponent[index / 32] >> UInt32(index % 32)) & 1 != 0 { result = multiply(result, power) }
        if index != bits - 1 { power = multiply(power, power) }
    }
    return multiply(result, [1])
}

private final class SecretInContext: NSObject, MTBignumContext {
    private func value(_ number: MTBignum) -> SecretInNumber { number as! SecretInNumber }
    private func unused() -> Never { preconditionFailure("Unused by secret chats") }

    func create() -> MTBignum { SecretInNumber() }
    func clone(_ other: MTBignum) -> MTBignum {
        let copy = SecretInNumber()
        copy.limbs = value(other).limbs
        return copy
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value word: UInt) {
        value(bignum).limbs = [UInt32(truncatingIfNeeded: word), UInt32(truncatingIfNeeded: word >> 32)]
        value(bignum).trim()
    }
    func assignHex(to bignum: MTBignum, value: String) { unused() }
    func assignBin(to bignum: MTBignum, value data: Data) {
        var limbs = [UInt32](repeating: 0, count: (data.count + 3) / 4)
        for (index, byte) in data.reversed().enumerated() {
            limbs[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        value(bignum).limbs = limbs
        value(bignum).trim()
    }
    func assignOne(to bignum: MTBignum) { value(bignum).limbs = [1] }
    func assignZero(to bignum: MTBignum) { value(bignum).limbs = [] }
    func isOne(_ bignum: MTBignum) -> Bool { value(bignum).limbs == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { value(bignum).limbs.isEmpty }
    func getBin(_ bignum: MTBignum) -> Data {
        var bytes: [UInt8] = []
        for limb in value(bignum).limbs.reversed() {
            for shift in [24, 16, 8, 0] { bytes.append(UInt8(truncatingIfNeeded: limb >> UInt32(shift))) }
        }
        return Data(bytes.drop(while: { $0 == 0 }))
    }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 0 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { Int32(secretInCompare(value(a).limbs, value(b).limbs)) }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { unused() }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { unused() }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { unused() }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        value(result).limbs = secretInModularPower(value(a).limbs, value(b).limbs, value(mod).limbs)
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { unused() }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        value(result).limbs = secretInSubtract(value(a).limbs, value(b).limbs)
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { unused() }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var power: [UInt32] = [1]
        for _ in 0 ..< value(b).limbs.first! { power = secretInMultiply(power, value(a).limbs) }
        value(result).limbs = power
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { unused() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var remainder: UInt = 0
        for limb in value(a).limbs.reversed() { remainder = ((remainder << 32) | UInt(limb)) % mod }
        return remainder
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { unused() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { unused() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { unused() }
}

final class SecretInProvider: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { SecretInContext() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("Unused by secret chats") }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure("Unused by secret chats") }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure("Unused by secret chats") }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure("Unused by secret chats") }
}

func secretInBytes(_ text: String) -> Data {
    var result = Data()
    for part in text.split(separator: "+") {
        let pieces = part.split(separator: "*")
        var chunk = Data()
        var index = pieces[0].startIndex
        while index < pieces[0].endIndex {
            let end = pieces[0].index(index, offsetBy: 2)
            chunk.append(UInt8(pieces[0][index ..< end], radix: 16)!)
            index = end
        }
        for _ in 0 ..< (pieces.count == 2 ? Int(pieces[1])! : 1) { result.append(chunk) }
    }
    return result
}

func secretInHex(_ data: Data) -> String {
    if data.count > 8, data.allSatisfy({ $0 == data.first }) {
        return String(format: "%02x*%d", data.first!, data.count)
    }
    return data.map { String(format: "%02x", $0) }.joined()
}

func secretInNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

let secretInPeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
let secretInUser = PeerId(4000)

func secretInState(_ input: [String: Any]) -> SecretChatState {
    let embedded: SecretChatEmbeddedState
    switch input["kind"] as! String {
    case "terminated": embedded = .terminated
    case "accepting": embedded = .handshake(.accepting)
    case "requested":
        embedded = .handshake(.requested(g: (input["g"] as! NSNumber).int32Value, p: MemoryBuffer(data: secretInBytes(input["p"] as! String)), a: MemoryBuffer(data: secretInBytes(input["a"] as! String))))
    case "basic": embedded = .basicLayer
    default:
        var rekey: SecretChatRekeySessionState?
        if let fields = input["rekey"] as? [String: Any] {
            let data: SecretChatRekeySessionData
            switch fields["data"] as! String {
            case "requesting": data = .requesting
            case "requested": data = .requested(a: MemoryBuffer(data: secretInBytes(fields["a"] as! String)), config: SecretChatEncryptionConfig(g: 3, p: MemoryBuffer(data: secretInBytes(fields["p"] as! String)), version: 1))
            case "accepting": data = .accepting
            default: data = .accepted(key: MemoryBuffer(data: secretInBytes(fields["key"] as! String)), keyFingerprint: (fields["fp"] as! NSNumber).int64Value)
            }
            rekey = SecretChatRekeySessionState(id: (fields["id"] as! NSNumber).int64Value, data: data)
        }
        let negotiation = SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: input["layer"] as! Int32)!, locallyRequestedLayer: (input["local"] as? NSNumber)?.int32Value, remotelyRequestedLayer: (input["remote"] as? NSNumber)?.int32Value)
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: negotiation, rekeyState: rekey, baseIncomingOperationIndex: (input["in"] as? NSNumber)?.int32Value ?? 0, baseOutgoingOperationIndex: (input["out"] as? NSNumber)?.int32Value ?? 0, topProcessedCanonicalIncomingOperationIndex: (input["top"] as? NSNumber)?.int32Value))
    }
    let keys = (input["keys"] as? [[Any]] ?? []).map { row -> SecretChatKey in
        let validity = (row[2] as? NSNumber).map { SecretChatKeyValidity.sequenceBasedIndexRange(fromCanonicalIndex: $0.int32Value) } ?? .indefinite
        return SecretChatKey(fingerprint: (row[0] as! NSNumber).int64Value, key: MemoryBuffer(data: secretInBytes(row[1] as! String)), validity: validity, useCount: (row[3] as! NSNumber).int32Value)
    }
    return SecretChatState(role: SecretChatRole(rawValue: input["role"] as? Int32 ?? 0)!, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: (input["timeout"] as? NSNumber)?.int32Value)
}

func secretInDescribe(_ state: SecretChatState?) -> Any {
    guard let state = state else { return NSNull() }
    var result: [String: Any] = ["role": state.role.rawValue]
    switch state.embeddedState {
    case .terminated: result["kind"] = "terminated"
    case let .handshake(handshake):
        switch handshake {
        case .accepting: result["kind"] = "accepting"
        case let .requested(g, p, a):
            result["kind"] = "requested"
            result["g"] = g
            result["p"] = secretInHex(p.makeData())
            result["a"] = secretInHex(a.makeData())
        }
    case .basicLayer: result["kind"] = "basic"
    case let .sequenceBasedLayer(sequence):
        result["kind"] = "sequence"
        result["layer"] = sequence.layerNegotiationState.activeLayer.rawValue
        result["local"] = secretInNull(sequence.layerNegotiationState.locallyRequestedLayer)
        result["remote"] = secretInNull(sequence.layerNegotiationState.remotelyRequestedLayer)
        result["in"] = sequence.baseIncomingOperationIndex
        result["out"] = sequence.baseOutgoingOperationIndex
        result["top"] = secretInNull(sequence.topProcessedCanonicalIncomingOperationIndex)
        if let rekey = sequence.rekeyState {
            let data: Any
            switch rekey.data {
            case .requesting: data = "requesting"
            case let .requested(a, config): data = ["requested", secretInHex(a.makeData()), secretInHex(config.p.makeData())]
            case .accepting: data = "accepting"
            case let .accepted(key, fingerprint): data = ["accepted", secretInHex(key.makeData()), fingerprint] as [Any]
            }
            result["rekey"] = [rekey.id, data] as [Any]
        }
    }
    result["keys"] = state.keychain.keys.map { key -> [Any] in
        var from: Any = NSNull()
        if case let .sequenceBasedIndexRange(index) = key.validity { from = index }
        return [key.fingerprint, secretInHex(key.key.makeData()), from, key.useCount]
    }
    if let timeout = state.messageAutoremoveTimeout { result["timeout"] = timeout }
    if let print = state.keyFingerprint { result["print"] = [secretInHex(print.sha1.data()), secretInHex(print.sha256.data())] }
    return result
}

private func secretInMessageId(_ id: MessageId) -> [Any] {
    [id.namespace, id.id]
}

private func secretInFile(_ file: SecretChatFileReference?) -> Any {
    guard let file = file else { return NSNull() }
    return [file.id, file.accessHash, file.size, file.datacenterId, file.keyFingerprint] as [Any]
}

private func secretInOutgoing(_ operation: SecretChatOutgoingOperationContents, rekey: Int64?) -> [Any] {
    switch operation {
    case let .initialHandshakeAccept(gA, accessHash, b): return ["accept", secretInHex(gA.makeData()), accessHash, b.length]
    case let .sendMessage(layer, id, file): return ["send", layer.rawValue, secretInMessageId(id), file != nil]
    case .sendStandaloneMessage: return ["standalone"]
    case let .readMessagesContent(layer, _, ids): return ["read", layer.rawValue, ids]
    case let .deleteMessages(layer, _, ids): return ["delete", layer.rawValue, ids]
    case let .screenshotMessages(layer, _, ids, id): return ["screenshot", layer.rawValue, ids, secretInMessageId(id)]
    case let .clearHistory(layer, _): return ["clear", layer.rawValue]
    case let .resendOperations(layer, _, from, to): return ["resend", layer.rawValue, from, to]
    case let .reportLayerSupport(layer, _, support): return ["report", layer.rawValue, support]
    case let .pfsRequestKey(layer, _, session, a): return ["pfsRequest", layer.rawValue, session == rekey, a.length]
    case let .pfsAcceptKey(layer, _, session, gA, b): return ["pfsAccept", layer.rawValue, session, secretInHex(gA.makeData()), b.length]
    case let .pfsAbortSession(layer, _, session): return ["pfsAbort", layer.rawValue, session]
    case let .pfsCommitKey(layer, _, session, fingerprint): return ["pfsCommit", layer.rawValue, session, fingerprint]
    case let .noop(layer, _): return ["noop", layer.rawValue]
    case let .setMessageAutoremoveTimeout(layer, _, timeout, id): return ["ttl", layer.rawValue, timeout, secretInMessageId(id)]
    case let .terminate(reportSpam, removal): return ["terminate", reportSpam, removal]
    }
}

private func secretInResource(_ resource: MediaResource, mediaBox: MediaBox) -> [Any] {
    var stored: Any = NSNull()
    if let path = mediaBox.completedResourcePath(resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
        stored = secretInHex(data)
    }
    if let file = resource as? SecretFileMediaResource {
        return ["secret", file.fileId, file.accessHash, file.containerSize, file.decryptedSize, file.datacenterId, secretInHex(file.key.aesKey), secretInHex(file.key.aesIv)]
    } else if resource is LocalFileMediaResource {
        return ["local", stored]
    } else if let file = resource as? CloudFileMediaResource {
        return ["cloudFile", file.datacenterId, file.volumeId, file.localId, file.secret, secretInNull(file.size), stored]
    } else if let file = resource as? CloudDocumentMediaResource {
        return ["document", file.datacenterId, file.fileId, file.accessHash, secretInNull(file.size)]
    }
    return [resource.id.stringRepresentation]
}

private func secretInRepresentation(_ representation: TelegramMediaImageRepresentation, mediaBox: MediaBox) -> [Any] {
    [representation.dimensions.width, representation.dimensions.height, secretInResource(representation.resource, mediaBox: mediaBox)]
}

private func secretInAttribute(_ attribute: TelegramMediaFileAttribute) -> [Any] {
    switch attribute {
    case let .FileName(name): return ["name", name]
    case let .Sticker(text, pack, _):
        if case let .name(name)? = pack { return ["sticker", text, name] }
        return ["sticker", text, NSNull()]
    case let .ImageSize(size): return ["size", size.width, size.height]
    case .Animated: return ["animated"]
    case let .Video(duration, size, flags, _, _, _, _): return ["video", duration, size.width, size.height, flags.rawValue]
    case let .Audio(voice, duration, title, performer, waveform):
        return ["audio", voice, duration, secretInNull(title), secretInNull(performer), secretInNull(waveform.map(secretInHex))]
    default: return ["other"]
    }
}

private func secretInMedia(_ media: Media, mediaBox: MediaBox) -> [Any] {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.imageId.id, image.representations.map { secretInRepresentation($0, mediaBox: mediaBox) }]
    } else if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.namespace, file.fileId.id, file.mimeType, secretInNull(file.size), secretInResource(file.resource, mediaBox: mediaBox), file.previewRepresentations.map { secretInRepresentation($0, mediaBox: mediaBox) }, file.attributes.map(secretInAttribute)]
    } else if let action = media as? TelegramMediaAction {
        switch action.action {
        case .historyScreenshot: return ["screenshot"]
        case let .messageAutoremoveTimeoutUpdated(period, _): return ["timeout", period]
        default: return ["action"]
        }
    } else if let map = media as? TelegramMediaMap {
        let venue: Any = map.venue.map { [secretInNull($0.title), secretInNull($0.address), secretInNull($0.provider), secretInNull($0.id), secretInNull($0.type)] as [Any] } ?? NSNull()
        return ["map", map.latitude, map.longitude, venue]
    } else if let contact = media as? TelegramMediaContact {
        return ["contact", contact.firstName, contact.lastName, contact.phoneNumber, secretInNull(contact.peerId?.toInt64())]
    } else if let webpage = media as? TelegramMediaWebpage {
        if case let .Pending(timeout, url) = webpage.content { return ["webpage", webpage.webpageId.namespace, timeout, secretInNull(url)] }
        return ["webpage"]
    }
    return ["unknown"]
}

private func secretInEntity(_ entity: MessageTextEntity) -> [Any] {
    var result: [Any] = [entity.range.lowerBound, entity.range.upperBound]
    switch entity.type {
    case .Mention: result.append("mention")
    case .Hashtag: result.append("hashtag")
    case .BotCommand: result.append("command")
    case .Url: result.append("url")
    case .Email: result.append("email")
    case .Bold: result.append("bold")
    case .Italic: result.append("italic")
    case .Code: result.append("code")
    case let .Pre(language): result += ["pre", secretInNull(language)]
    case let .TextUrl(url): result += ["textUrl", url]
    case .Strikethrough: result.append("strike")
    case .Underline: result.append("underline")
    case let .BlockQuote(collapsed): result += ["quote", collapsed]
    case .Spoiler: result.append("spoiler")
    case let .CustomEmoji(pack, fileId): result += ["emoji", pack != nil, fileId]
    default: result.append("other")
    }
    return result
}

private func secretInMessageAttribute(_ attribute: MessageAttribute) -> [Any] {
    if let entities = attribute as? TextEntitiesMessageAttribute {
        return ["entities", entities.entities.map(secretInEntity)]
    } else if let bot = attribute as? InlineBotMessageAttribute {
        return ["via", secretInNull(bot.title), secretInNull(bot.peerId?.toInt64())]
    } else if let notification = attribute as? NotificationInfoMessageAttribute {
        return ["notify", notification.flags.rawValue]
    } else if let consumable = attribute as? ConsumableContentMessageAttribute {
        return ["consumable", consumable.consumed]
    } else if let autoremove = attribute as? AutoremoveTimeoutMessageAttribute {
        return ["autoremove", autoremove.timeout, secretInNull(autoremove.countdownBeginTime)]
    } else if let reply = attribute as? ReplyMessageAttribute {
        return ["reply", secretInMessageId(reply.messageId)]
    }
    return [String(describing: type(of: attribute))]
}

private func secretInMessage(_ message: Message, mediaBox: MediaBox) -> [String: Any] {
    var result: [String: Any] = ["id": secretInMessageId(message.id), "guid": secretInNull(message.globallyUniqueId), "date": message.timestamp, "flags": message.flags.rawValue, "text": message.text, "from": secretInNull(message.author?.id.toInt64())]
    if !message.tags.isEmpty { result["tags"] = message.tags.rawValue }
    if !message.globalTags.isEmpty { result["global"] = message.globalTags.rawValue }
    if let group = message.groupingKey { result["group"] = group }
    if !message.attributes.isEmpty { result["attrs"] = message.attributes.map(secretInMessageAttribute) }
    if !message.media.isEmpty { result["media"] = message.media.map { secretInMedia($0, mediaBox: mediaBox) } }
    return result
}

func secretInDump(_ parts: [String], postbox: Postbox, transaction: Transaction) -> [String: Any] {
    var result: [String: Any] = [:]
    for part in parts {
        switch part {
        case "state": result[part] = secretInDescribe(transaction.getPeerChatState(secretInPeer) as? SecretChatState)
        case "peer":
            if let peer = transaction.getPeer(secretInPeer) as? TelegramSecretChat {
                result[part] = [peer.embeddedState.rawValue, secretInNull(peer.messageAutoremoveTimeout), peer.role.rawValue, peer.accessHash, peer.regularPeerId.toInt64(), peer.creationDate] as [Any]
            } else {
                result[part] = NSNull()
            }
        case "incoming":
            var rows: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: secretInPeer, tag: OperationLogTags.SecretIncomingDecrypted, { entry in
                let operation = entry.contents as! SecretChatIncomingDecryptedOperation
                let sequence: Any = operation.sequenceInfo.map { [$0.topReceivedOperationIndex, $0.operationIndex] } ?? NSNull()
                rows.append([entry.tagLocalIndex, operation.timestamp, operation.layer, sequence, secretInHex(operation.contents.makeData()), secretInFile(operation.file)])
                return true
            })
            result[part] = rows
        case "encrypted":
            var rows: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: secretInPeer, tag: OperationLogTags.SecretIncomingEncrypted, { entry in
                let operation = entry.contents as! SecretChatIncomingEncryptedOperation
                rows.append([entry.tagLocalIndex, operation.globallyUniqueId, operation.timestamp, operation.type.value, operation.keyFingerprint, operation.contents.length, secretInFile(operation.mediaFileReference)])
                return true
            })
            result[part] = rows
        case "outgoing":
            var rekey: Int64?
            if let state = transaction.getPeerChatState(secretInPeer) as? SecretChatState, case let .sequenceBasedLayer(sequence) = state.embeddedState {
                rekey = sequence.rekeyState?.id
            }
            var rows: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: secretInPeer, tag: OperationLogTags.SecretOutgoing, { entry in
                let operation = entry.contents as! SecretChatOutgoingOperation
                rows.append([entry.tagLocalIndex, secretInNull(entry.mergedIndex)] + secretInOutgoing(operation.contents, rekey: rekey))
                return true
            })
            result[part] = rows
        case "messages":
            var rows: [[String: Any]] = []
            for namespace in [Namespaces.Message.SecretIncoming, Namespaces.Message.Local] {
                for id in 0 ..< 48 {
                    if let message = transaction.getMessage(MessageId(peerId: secretInPeer, namespace: namespace, id: Int32(id))) {
                        rows.append(secretInMessage(message, mediaBox: postbox.mediaBox))
                    }
                }
            }
            result[part] = rows
        default: preconditionFailure(part)
        }
    }
    return result
}

func secretInWithPostbox(_ host: OfflineAccountCase, _ body: (Postbox) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-in-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        postbox.mediaBox.dataQueue.sync {}
        _ = try? host.first(postbox.mediaBox.storageBox.totalSize())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.totalSize())
        Postbox.sharedQueue.sync {}
    }
    try body(postbox)
}

func secretInSetup(_ input: [String: Any], postbox: Postbox, host: OfflineAccountCase) throws {
    let user = host.fixtureUser(4000)
    _ = try host.first(postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
    })
    guard let fields = input["chat"] as? [String: Any] else { return }
    let state = secretInState(fields)
    _ = try host.first(postbox.transaction { transaction in
        let peer = TelegramSecretChat(id: secretInPeer, creationDate: 1700, regularPeerId: secretInUser, accessHash: 99, role: state.role, embeddedState: state.embeddedState.peerState, messageAutoremoveTimeout: state.messageAutoremoveTimeout)
        updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
        transaction.setPeerChatState(secretInPeer, state: state)
    })
}

func secretInStep(_ step: [String: Any], postbox: Postbox, host: OfflineAccountCase, provider: EncryptionProvider) throws -> Any? {
    switch step["do"] as! String {
    case "add":
        _ = try host.first(postbox.transaction { transaction in
            var base: Int32 = 0
            if let state = transaction.getPeerChatState(secretInPeer) as? SecretChatState, case let .sequenceBasedLayer(sequence) = state.embeddedState {
                base = sequence.baseIncomingOperationIndex
            }
            for row in step["ops"] as! [[String: Any]] {
                let sequence = (row["seq"] as? [NSNumber]).map { SecretChatOperationSequenceInfo(topReceivedOperationIndex: $0[0].int32Value, operationIndex: $0[1].int32Value) }
                let file = (row["file"] as? [NSNumber]).map { SecretChatFileReference(id: $0[0].int64Value, accessHash: $0[1].int64Value, size: $0[2].int64Value, datacenterId: $0[3].int32Value, keyFingerprint: $0[4].int32Value) }
                let index: StorePeerOperationLogEntryTagLocalIndex
                if let tag = row["tag"] as? NSNumber {
                    index = .manual(tag.int32Value)
                } else if let sequence = sequence {
                    index = .manual(base + sequence.operationIndex)
                } else {
                    index = .automatic
                }
                let operation = SecretChatIncomingDecryptedOperation(timestamp: (row["date"] as! NSNumber).int32Value, layer: (row["layer"] as! NSNumber).int32Value, sequenceInfo: sequence, contents: MemoryBuffer(data: secretInBytes(row["body"] as! String)), file: file)
                transaction.operationLogAddEntry(peerId: secretInPeer, tag: OperationLogTags.SecretIncomingDecrypted, tagLocalIndex: index, tagMergedIndex: .none, contents: operation)
            }
        })
        return nil
    case "noop":
        _ = try host.first(postbox.transaction { transaction in
            for _ in 0 ..< (step["count"] as! Int) {
                transaction.operationLogAddEntry(peerId: secretInPeer, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: .noop(layer: .layer46, actionGloballyUniqueId: 0), mutable: true, delivered: false))
            }
        })
        return nil
    case "process":
        return try host.first(postbox.transaction { transaction -> [String: Any] in
            let result = processSecretChatIncomingDecryptedOperations(encryptionProvider: provider, mediaBox: postbox.mediaBox, transaction: transaction, peerId: secretInPeer)
            return ["added": result.addedMessages.map { secretInNull($0.globallyUniqueId) }]
        })
    case "dump":
        postbox.mediaBox.dataQueue.sync {}
        return try host.first(postbox.transaction { transaction in
            secretInDump(step["parts"] as! [String], postbox: postbox, transaction: transaction)
        })
    default:
        preconditionFailure(step["do"] as! String)
    }
}

func observeLinkedSecretInLayers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try secretInWithPostbox(host) { postbox in
        try secretInSetup(input, postbox: postbox, host: host)
        for step in input["steps"] as! [[String: Any]] {
            if let result = try secretInStep(step, postbox: postbox, host: host, provider: SecretInProvider()) {
                results.append(result)
            }
        }
    }
    return results
}
#endif
