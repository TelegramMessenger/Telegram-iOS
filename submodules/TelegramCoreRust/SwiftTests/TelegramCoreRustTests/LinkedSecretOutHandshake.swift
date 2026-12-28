#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func shakeHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func shakeData(_ hex: String) -> Data {
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func shakeInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func shakeInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private final class ShakeNumber: NSObject, MTBignum {
    var limbs: [UInt32] = []
}

private func shakeNumber(_ value: MTBignum) -> ShakeNumber {
    value as! ShakeNumber
}

private func shakeTrimmed(_ value: [UInt32]) -> [UInt32] {
    var result = value
    while result.last == 0 {
        result.removeLast()
    }
    return result
}

private func shakeCompare(_ a: [UInt32], _ b: [UInt32]) -> Int32 {
    if a.count != b.count {
        return a.count < b.count ? -1 : 1
    }
    var i = a.count - 1
    while i >= 0 {
        if a[i] != b[i] {
            return a[i] < b[i] ? -1 : 1
        }
        i -= 1
    }
    return 0
}

private func shakeSubtract(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = a
    var borrow: UInt32 = 0
    var i = 0
    while i < result.count {
        let (first, firstBorrow) = result[i].subtractingReportingOverflow(i < b.count ? b[i] : 0)
        let (second, secondBorrow) = first.subtractingReportingOverflow(borrow)
        result[i] = second
        borrow = firstBorrow || secondBorrow ? 1 : 0
        i += 1
    }
    return shakeTrimmed(result)
}

private func shakeMultiply(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
    var result = [UInt32](repeating: 0, count: a.count + b.count)
    result.withUnsafeMutableBufferPointer { result in
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                var i = 0
                while i < a.count {
                    var carry: UInt64 = 0
                    var j = 0
                    while j < b.count {
                        let value = UInt64(a[i]) &* UInt64(b[j]) &+ UInt64(result[i &+ j]) &+ carry
                        result[i &+ j] = UInt32(truncatingIfNeeded: value)
                        carry = value >> 32
                        j &+= 1
                    }
                    result[i &+ b.count] = UInt32(truncatingIfNeeded: carry)
                    i &+= 1
                }
            }
        }
    }
    return shakeTrimmed(result)
}

private func shakeRemainder(_ value: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var result: [UInt32] = []
    var index = value.count * 32 - 1
    while index >= 0 {
        var carry = (value[index / 32] >> UInt32(index % 32)) & 1
        var i = 0
        while i < result.count {
            let next = result[i] >> 31
            result[i] = (result[i] << 1) | carry
            carry = next
            i += 1
        }
        if carry != 0 {
            result.append(carry)
        }
        if shakeCompare(result, modulus) >= 0 {
            result = shakeSubtract(result, modulus)
        }
        index -= 1
    }
    return result
}

private func shakeMontgomery(_ value: [UInt32], _ modulus: [UInt32], _ factor: UInt32) -> [UInt32] {
    let width = modulus.count
    var total = value + [UInt32](repeating: 0, count: 2 * width + 1 - value.count)
    total.withUnsafeMutableBufferPointer { total in
        modulus.withUnsafeBufferPointer { modulus in
            var i = 0
            while i < width {
                let multiplier = UInt64(total[i] &* factor)
                var carry: UInt64 = 0
                var j = 0
                while j < width {
                    let sum = UInt64(total[i &+ j]) &+ multiplier &* UInt64(modulus[j]) &+ carry
                    total[i &+ j] = UInt32(truncatingIfNeeded: sum)
                    carry = sum >> 32
                    j &+= 1
                }
                var k = i &+ width
                while carry != 0 {
                    let sum = UInt64(total[k]) &+ carry
                    total[k] = UInt32(truncatingIfNeeded: sum)
                    carry = sum >> 32
                    k &+= 1
                }
                i &+= 1
            }
        }
    }
    let result = shakeTrimmed(Array(total[width...]))
    return shakeCompare(result, modulus) >= 0 ? shakeSubtract(result, modulus) : result
}

private func shakeModularPower(_ base: [UInt32], _ exponent: [UInt32], _ modulus: [UInt32]) -> [UInt32] {
    var inverse: UInt32 = 1
    for _ in 0 ..< 5 {
        inverse = inverse &* (2 &- modulus[0] &* inverse)
    }
    let factor = 0 &- inverse
    var radix = [UInt32](repeating: 0, count: 2 * modulus.count)
    radix.append(1)
    var power = shakeMontgomery(shakeMultiply(shakeRemainder(base, modulus), shakeRemainder(radix, modulus)), modulus, factor)
    var result = shakeMontgomery(shakeRemainder(radix, modulus), modulus, factor)
    for index in 0 ..< exponent.count * 32 {
        if (exponent[index / 32] >> UInt32(index % 32)) & 1 != 0 {
            result = shakeMontgomery(shakeMultiply(result, power), modulus, factor)
        }
        power = shakeMontgomery(shakeMultiply(power, power), modulus, factor)
    }
    return shakeMontgomery(result, modulus, factor)
}

private final class ShakeContext: NSObject, MTBignumContext {
    func create() -> MTBignum { ShakeNumber() }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}

    func assignWord(to bignum: MTBignum, value: UInt) {
        shakeNumber(bignum).limbs = shakeTrimmed([UInt32(truncatingIfNeeded: value), UInt32(truncatingIfNeeded: value >> 32)])
    }

    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }

    func assignBin(to bignum: MTBignum, value: Data) {
        var limbs = [UInt32](repeating: 0, count: (value.count + 3) / 4)
        for (index, byte) in value.reversed().enumerated() {
            limbs[index / 4] |= UInt32(byte) << UInt32(8 * (index % 4))
        }
        shakeNumber(bignum).limbs = shakeTrimmed(limbs)
    }

    func assignOne(to bignum: MTBignum) {
        self.assignWord(to: bignum, value: 1)
    }

    func assignZero(to bignum: MTBignum) {
        self.assignWord(to: bignum, value: 0)
    }

    func isOne(_ bignum: MTBignum) -> Bool { preconditionFailure() }
    func isZero(_ bignum: MTBignum) -> Bool { preconditionFailure() }

    func getBin(_ bignum: MTBignum) -> Data {
        var result = Data()
        for limb in shakeNumber(bignum).limbs.reversed() {
            for shift in [24, 16, 8, 0] {
                let byte = UInt8(truncatingIfNeeded: limb >> UInt32(shift))
                if byte != 0 || !result.isEmpty {
                    result.append(byte)
                }
            }
        }
        return result
    }

    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }

    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        shakeCompare(shakeNumber(a).limbs, shakeNumber(b).limbs)
    }

    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }

    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        shakeNumber(result).limbs = shakeModularPower(shakeNumber(a).limbs, shakeNumber(b).limbs, shakeNumber(mod).limbs)
        return true
    }

    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }

    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(shakeCompare(shakeNumber(a).limbs, shakeNumber(b).limbs) >= 0)
        shakeNumber(result).limbs = shakeSubtract(shakeNumber(a).limbs, shakeNumber(b).limbs)
        return true
    }

    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }

    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        var power = shakeNumber(a).limbs
        var product: [UInt32] = [1]
        var remaining = shakeNumber(b).limbs.first ?? 0
        while remaining != 0 {
            if remaining & 1 != 0 {
                product = shakeMultiply(product, power)
            }
            remaining >>= 1
            if remaining != 0 {
                power = shakeMultiply(power, power)
            }
        }
        shakeNumber(result).limbs = product
        return true
    }

    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }

    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        var remainder: UInt64 = 0
        for limb in shakeNumber(a).limbs.reversed() {
            remainder = (remainder << 32 | UInt64(limb)) % UInt64(mod)
        }
        return UInt(remainder)
    }

    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure() }
}

final class LinkedSecretOutCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { ShakeContext() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

final class LinkedSecretOutKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! { nil }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private let shakePeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7))

private func shakeState(_ fields: [String: Any]) -> SecretChatState {
    let keys = (fields["keys"] as! [[Any]]).map { values in
        SecretChatKey(fingerprint: shakeInt(values[0]), key: MemoryBuffer(data: shakeData(values[1] as! String)), validity: values[2] is NSNull ? .indefinite : .sequenceBasedIndexRange(fromCanonicalIndex: shakeInt32(values[2])), useCount: 0)
    }
    let embedded: SecretChatEmbeddedState
    switch fields["kind"] as! String {
    case "accepting": embedded = .handshake(.accepting)
    case "terminated": embedded = .terminated
    case "basic": embedded = .basicLayer
    default:
        var rekey: SecretChatRekeySessionState?
        if let values = fields["rekey"] as? [Any] {
            let data: SecretChatRekeySessionData = (values[0] as! String) == "requesting" ? .requesting : .accepting
            rekey = SecretChatRekeySessionState(id: shakeInt(values[1]), data: data)
        }
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: rekey, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
    }
    return SecretChatState(role: (fields["role"] as! String) == "creator" ? .creator : .participant, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: nil)
}

private func shakeDescription(_ state: SecretChatState) -> [String: Any] {
    var result: [String: Any] = [:]
    switch state.embeddedState {
    case .terminated: result["kind"] = "terminated"
    case .handshake: result["kind"] = "handshake"
    case .basicLayer: result["kind"] = "basic"
    case let .sequenceBasedLayer(sequence):
        result["kind"] = "sequence"
        result["layer"] = [Int(sequence.layerNegotiationState.activeLayer.rawValue), sequence.layerNegotiationState.locallyRequestedLayer.map { Int($0) as Any } ?? NSNull(), sequence.layerNegotiationState.remotelyRequestedLayer.map { Int($0) as Any } ?? NSNull()]
        result["base"] = [Int(sequence.baseIncomingOperationIndex), Int(sequence.baseOutgoingOperationIndex), sequence.topProcessedCanonicalIncomingOperationIndex.map { Int($0) as Any } ?? NSNull()]
        if let rekey = sequence.rekeyState {
            switch rekey.data {
            case .requesting: result["rekey"] = [rekey.id, "requesting"]
            case .accepting: result["rekey"] = [rekey.id, "accepting"]
            case let .requested(a, config): result["rekey"] = [rekey.id, "requested", shakeHex(a.makeData()), config.g, shakeHex(config.p.makeData()), config.version]
            case let .accepted(key, fingerprint): result["rekey"] = [rekey.id, "accepted", shakeHex(key.makeData()), fingerprint]
            }
        } else {
            result["rekey"] = NSNull()
        }
    }
    result["keys"] = state.keychain.keys.map { key -> [Any] in
        let validity: Any
        if case let .sequenceBasedIndexRange(from) = key.validity {
            validity = from
        } else {
            validity = NSNull()
        }
        return [key.fingerprint, shakeHex(key.key.makeData()), validity, key.useCount]
    }
    result["digest"] = state.keyFingerprint.map { [shakeHex($0.sha1.data()), shakeHex($0.sha256.data())] as Any } ?? NSNull()
    return result
}

private func shakeLayer(_ fields: [String: Any]) -> SecretChatSequenceBasedLayer {
    (fields["layer"] as? NSNumber).map { SecretChatSequenceBasedLayer(rawValue: $0.int32Value)! } ?? .layer144
}

private func shakeOperation(_ fields: [String: Any]) -> SecretChatOutgoingOperationContents {
    switch fields["op"] as! String {
    case "accept":
        return .initialHandshakeAccept(gA: MemoryBuffer(data: shakeData(fields["gA"] as! String)), accessHash: shakeInt(fields["hash"]), b: MemoryBuffer(data: shakeData(fields["b"] as! String)))
    case "request":
        return .pfsRequestKey(layer: shakeLayer(fields), actionGloballyUniqueId: shakeInt(fields["action"]), rekeySessionId: shakeInt(fields["session"]), a: MemoryBuffer(data: shakeData(fields["a"] as! String)))
    case "acceptKey":
        return .pfsAcceptKey(layer: shakeLayer(fields), actionGloballyUniqueId: shakeInt(fields["action"]), rekeySessionId: shakeInt(fields["session"]), gA: MemoryBuffer(data: shakeData(fields["gA"] as! String)), b: MemoryBuffer(data: shakeData(fields["b"] as! String)))
    default:
        return .terminate(reportSpam: fields["spam"] as! Bool, requestRemoteHistoryRemoval: fields["history"] as! Bool)
    }
}

private func shakePlain(_ payload: Data, keys: [SecretChatKey], role: SecretChatRole) -> [String: Any] {
    let bytes = [UInt8](payload)
    var length = Int(bytes[28])
    var prefix = 1
    if length == 254 {
        length = Int(bytes[29]) | Int(bytes[30]) << 8 | Int(bytes[31]) << 16
        prefix = 4
    }
    let data = Data(bytes[(28 + prefix) ..< (28 + prefix + length)])
    var result: [String: Any] = ["head": shakeHex(payload.prefix(28))]
    for key in keys {
        let peer: SecretChatRole = role == .creator ? .participant : .creator
        if let plain = [SecretChatEncryptionMode.v2(role: peer), .v1].lazy.compactMap({ withDecryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: $0), data: MemoryBuffer(data: data)) }).first {
            result["fingerprint"] = key.fingerprint
            result["plain"] = shakeHex(plain.makeData())
            break
        }
    }
    return result
}

func observeLinkedSecretOutHandshake(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-shake-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let engine = ScriptedEngine()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: LinkedSecretOutCrypto())
    network.context.keychain = LinkedSecretOutKeychain()
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    let replies = Atomic<[String: [[String: Any]]]>(value: input["replies"] as! [String: [[String: Any]]])
    let requests = Atomic<[(String, Data)]>(value: [])
    let configAsked = DispatchSemaphore(value: 0)
    for method in ["messages.getDhConfig", "messages.acceptEncryption", "messages.sendEncryptedService", "messages.discardEncryption", "messages.reportEncryptedSpam"] {
        engine.route(method) { payload in
            _ = requests.modify { $0 + [(method, payload)] }
            var reply: [String: Any]?
            _ = replies.modify { all in
                var all = all
                if var queue = all[method], !queue.isEmpty {
                    reply = queue.removeFirst()
                    all[method] = queue
                }
                return all
            }
            if method == "messages.getDhConfig" {
                configAsked.signal()
            }
            if let value = reply?["ok"] as? String {
                return .value(shakeData(value))
            }
            return .error((reply?["error"] as? String) ?? "UNSCRIPTED")
        }
    }
    let chat = input["chat"] as! [String: Any]
    let initial = shakeState(chat)
    _ = try host.first(postbox.transaction { transaction -> Void in
        if input["peer"] as! Bool {
            let peer = TelegramSecretChat(id: shakePeer, creationDate: 1, regularPeerId: PeerId(77), accessHash: 4007, role: initial.role, embeddedState: initial.embeddedState.peerState, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [host.fixtureUser(77), peer], update: { _, updated in updated })
        }
        transaction.setPeerChatState(shakePeer, state: initial)
        if let flags = input["status"] as? NSNumber {
            transaction.updatePeerCachedData(peerIds: Set([shakePeer]), update: { _, _ in
                CachedSecretChatData(peerStatusSettings: PeerStatusSettings(flags: PeerStatusSettings.Flags(rawValue: flags.int32Value), requestChatTitle: "title"))
            })
        }
        transaction.operationLogAddEntry(peerId: shakePeer, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: shakeOperation(input["op"] as! [String: Any]), mutable: true, delivered: false))
    })
    var output: [String: Any] = [:]
    let done = DispatchSemaphore(value: 0)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    let disposable = managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: PeerId(1000), mode: .standaloneComplete(peerId: shakePeer)).start(completed: {
        done.signal()
    })
    if input["stuck"] as! Bool {
        _ = configAsked.wait(timeout: .now() + 10)
        output["completed"] = done.wait(timeout: .now() + 0.6) == .success
    } else {
        output["completed"] = done.wait(timeout: .now() + 10) == .success
    }
    disposable.dispose()
    _ = try host.first(postbox.transaction { transaction -> Void in
        let state = transaction.getPeerChatState(shakePeer) as! SecretChatState
        output["state"] = shakeDescription(state)
        output["peer"] = (transaction.getPeer(shakePeer) as? TelegramSecretChat).map { Int($0.embeddedState.rawValue) as Any } ?? NSNull()
        let cached = transaction.getPeerCachedData(peerId: shakePeer) as? CachedSecretChatData
        output["status"] = cached?.peerStatusSettings.map { [Int($0.flags.rawValue), $0.requestChatTitle ?? ""] as [Any] as Any } ?? NSNull()
        var log: [[Any]] = []
        transaction.operationLogEnumerateEntries(peerId: shakePeer, tag: OperationLogTags.SecretOutgoing) { entry in
            let operation = entry.contents as! SecretChatOutgoingOperation
            let name: String
            switch operation.contents {
            case .initialHandshakeAccept: name = "accept"
            case .pfsRequestKey: name = "request"
            case .pfsAcceptKey: name = "acceptKey"
            case .terminate: name = "terminate"
            case .reportLayerSupport: name = "report"
            default: name = "other"
            }
            log.append([entry.tagLocalIndex, entry.mergedIndex != nil, operation.mutable, operation.delivered, name])
            return true
        }
        output["log"] = log
        output["requests"] = requests.with { $0 }.map { method, payload -> [String: Any] in
            var result: [String: Any]
            if method == "messages.sendEncryptedService" {
                result = shakePlain(payload, keys: state.keychain.keys, role: state.role)
            } else {
                result = ["payload": shakeHex(payload)]
            }
            result["method"] = method
            return result
        }
    })
    return output
}
#endif
