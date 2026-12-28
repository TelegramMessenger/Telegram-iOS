#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let x3SecretPeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(78))
private let x3SecretUser = PeerId(4000)
private let x3SecretPrime = Data([0xc7,0x1c,0xae,0xb9,0xc6,0xb1,0xc9,0x04,0x8e,0x6c,0x52,0x2f,0x70,0xf1,0x3f,0x73,0x98,0x0d,0x40,0x23,0x8e,0x3e,0x21,0xc1,0x49,0x34,0xd0,0x37,0x56,0x3d,0x93,0x0f,0x48,0x19,0x8a,0x0a,0xa7,0xc1,0x40,0x58,0x22,0x94,0x93,0xd2,0x25,0x30,0xf4,0xdb,0xfa,0x33,0x6f,0x6e,0x0a,0xc9,0x25,0x13,0x95,0x43,0xae,0xd4,0x4c,0xce,0x7c,0x37,0x20,0xfd,0x51,0xf6,0x94,0x58,0x70,0x5a,0xc6,0x8c,0xd4,0xfe,0x6b,0x6b,0x13,0xab,0xdc,0x97,0x46,0x51,0x29,0x69,0x32,0x84,0x54,0xf1,0x8f,0xaf,0x8c,0x59,0x5f,0x64,0x24,0x77,0xfe,0x96,0xbb,0x2a,0x94,0x1d,0x5b,0xcd,0x1d,0x4a,0xc8,0xcc,0x49,0x88,0x07,0x08,0xfa,0x9b,0x37,0x8e,0x3c,0x4f,0x3a,0x90,0x60,0xbe,0xe6,0x7c,0xf9,0xa4,0xa4,0xa6,0x95,0x81,0x10,0x51,0x90,0x7e,0x16,0x27,0x53,0xb5,0x6b,0x0f,0x6b,0x41,0x0d,0xba,0x74,0xd8,0xa8,0x4b,0x2a,0x14,0xb3,0x14,0x4e,0x0e,0xf1,0x28,0x47,0x54,0xfd,0x17,0xed,0x95,0x0d,0x59,0x65,0xb4,0xb9,0xdd,0x46,0x58,0x2d,0xb1,0x17,0x8d,0x16,0x9c,0x6b,0xc4,0x65,0xb0,0xd6,0xff,0x9c,0xa3,0x92,0x8f,0xef,0x5b,0x9a,0xe4,0xe4,0x18,0xfc,0x15,0xe8,0x3e,0xbe,0xa0,0xf8,0x7f,0xa9,0xff,0x5e,0xed,0x70,0x05,0x0d,0xed,0x28,0x49,0xf4,0x7b,0xf9,0x59,0xd9,0x56,0x85,0x0c,0xe9,0x29,0x85,0x1f,0x0d,0x81,0x15,0xf6,0x35,0xb1,0x05,0xee,0x2e,0x4e,0x15,0xd0,0x4b,0x24,0x54,0xbf,0x6f,0x4f,0xad,0xf0,0x34,0xb1,0x04,0x03,0x11,0x9c,0xd8,0xe3,0xb9,0x2f,0xcc,0x5b] as [UInt8])

private final class X3SecretNumber: NSObject, MTBignum {
    var kind = 0
}

private final class X3SecretContext: NSObject, MTBignumContext {
    let accepts: Bool

    init(accepts: Bool) {
        self.accepts = accepts
    }

    func create() -> MTBignum { X3SecretNumber() }
    func clone(_ other: MTBignum) -> MTBignum { other }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {}
    func assignHex(to bignum: MTBignum, value: String) {}
    func assignBin(to bignum: MTBignum, value: Data) {}
    func assignOne(to bignum: MTBignum) { (bignum as! X3SecretNumber).kind = 1 }
    func assignZero(to bignum: MTBignum) {}
    func isOne(_ bignum: MTBignum) -> Bool { false }
    func isZero(_ bignum: MTBignum) -> Bool { false }
    func getBin(_ bignum: MTBignum) -> Data { Data(repeating: 1, count: 256) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { 1 }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        if !self.accepts { return 0 }
        return (b as! X3SecretNumber).kind == 2 ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { true }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        (result as! X3SecretNumber).kind = 2
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { true }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { true }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { 0 }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { true }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { X3SecretNumber() }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { X3SecretNumber() }
}

private final class X3SecretKeychain: NSObject, MTKeychain {
    func setObject(_ object: Any, forKey aKey: String, group: String) {}
    func dictionary(forKey aKey: String, group: String) -> [AnyHashable: Any]? { nil }
    func number(forKey aKey: String, group: String) -> NSNumber? { nil }
    func removeObject(forKey aKey: String, group: String) {}
}

private final class X3SecretProvider: NSObject, EncryptionProvider {
    let accepts: Bool

    init(accepts: Bool) {
        self.accepts = accepts
    }

    func createBignumContext() -> MTBignumContext { X3SecretContext(accepts: self.accepts) }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure() }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { data }
}

private func x3SecretTransaction(_ postbox: Postbox, _ host: OfflineAccountCase, _ body: @escaping (Transaction) -> Void) throws {
    _ = try host.first(postbox.transaction { transaction -> Bool in
        body(transaction)
        return true
    })
}

private func x3SecretState(_ embedded: SecretChatEmbeddedState) -> SecretChatState {
    return SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: [SecretChatKey(fingerprint: 1, key: MemoryBuffer(data: Data(count: 256)), validity: .indefinite, useCount: 0)]), keyFingerprint: nil, messageAutoremoveTimeout: nil)
}

func observeLinkedX3SecretTraps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output = ""
    try host.withAccount { account, _ in
        let item = input["item"] as! String
        let directory = account.basePath + "/x3-secret"
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
        let postbox = try host.first(openPostbox(basePath: directory, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        })
        let engine = ScriptedEngine()
        let network = Network.makeForTesting(engine: engine, basePath: directory, encryptionProvider: X3SecretProvider(accepts: item != "unsafe_ga"))
        network.context.keychain = X3SecretKeychain()
        var prime = wireWords(0x2c221edd, 4)
        prime.append(contentsOf: [0xfe, 0x00, 0x01, 0x00])
        prime.append(x3SecretPrime)
        prime.append(wireWords(1, 0))
        let dhConfig = prime
        engine.route("messages.getDhConfig") { _ in .value(dhConfig) }
        engine.route("messages.acceptEncryption") { _ in .rpcError(400, "ENCRYPTION_DECLINED") }

        let messageId = MessageId(peerId: x3SecretPeer, namespace: Namespaces.Message.Local, id: 5)
        let handshake = SecretChatOutgoingOperationContents.initialHandshakeAccept(gA: MemoryBuffer(data: Data(repeating: 2, count: 256)), accessHash: 1, b: MemoryBuffer(data: Data(repeating: 3, count: 256)))
        let contents: SecretChatOutgoingOperationContents
        var state: SecretChatState? = x3SecretState(.basicLayer)
        switch item {
        case "unsafe_ga", "accept_without_state":
            contents = handshake
            state = nil
        case "layer46":
            contents = .clearHistory(layer: .layer46, actionGloballyUniqueId: 5)
        case "layer73":
            contents = .clearHistory(layer: .layer73, actionGloballyUniqueId: 5)
        case "layer101":
            contents = .clearHistory(layer: .layer101, actionGloballyUniqueId: 5)
        case "layer144":
            contents = .clearHistory(layer: .layer144, actionGloballyUniqueId: 5)
        case "missing_message_terminated":
            contents = .sendMessage(layer: .layer144, id: messageId, file: nil)
            state = x3SecretState(.terminated)
        default:
            contents = .sendMessage(layer: .layer144, id: messageId, file: nil)
        }

        let resource = LocalFileMediaResource(fileId: 9)
        if item == "replaced_entry" {
            postbox.mediaBox.storeResourceData(resource.id, data: Data([1]), synchronous: true)
        }
        let storedState = state
        var tagLocalIndex: Int32 = 0
        try x3SecretTransaction(postbox, host) { transaction in
            let peer = TelegramSecretChat(id: x3SecretPeer, creationDate: 1700, regularPeerId: x3SecretUser, accessHash: 99, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            if let storedState {
                transaction.setPeerChatState(x3SecretPeer, state: storedState)
            }
            if item == "replaced_entry" {
                let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 90), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                let _ = transaction.addMessages([StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "", attributes: [], media: [image])], location: .Random)
            }
            tagLocalIndex = transaction.operationLogGetNextEntryLocalIndex(peerId: x3SecretPeer, tag: OperationLogTags.SecretOutgoing)
            transaction.operationLogAddEntry(peerId: x3SecretPeer, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: contents, mutable: true, delivered: false))
        }
        let entryIndex = tagLocalIndex
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in
            let done = DispatchSemaphore(value: 0)
            let _ = postbox.transaction({ transaction in
                transaction.operationLogUpdateEntry(peerId: x3SecretPeer, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: entryIndex, { _ in
                    return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .update(SynchronizeLocalizationUpdatesOperation()))
                })
            }).start(completed: { done.signal() })
            _ = done.wait(timeout: .now() + 10)
            return nil
        }, backgroundUpload: { _, _, _ in .single(nil) })
        let subscription = managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: account.peerId, mode: .all).start()
        Thread.sleep(forTimeInterval: 20)
        output = "alive"
        subscription.dispose()
    }
    return output
}
#endif
