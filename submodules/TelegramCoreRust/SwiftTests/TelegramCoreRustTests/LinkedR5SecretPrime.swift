#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class R5PrimeKeychain: NSObject, MTKeychain {
    private let accepted: String

    init(accepted: String) {
        self.accepted = accepted
    }

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {}
    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! { nil }
    func number(forKey aKey: String!, group: String!) -> NSNumber! {
        group == "primes" && aKey == self.accepted ? NSNumber(value: true) : nil
    }
    func removeObject(forKey aKey: String!, group: String!) {}
}

private let r5PrimePeer = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(7))

private func r5PrimeData(_ value: Any?) -> Data {
    let hex = value as! String
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func r5PrimeHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func observeLinkedR5SecretPrime(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("r5-prime-\(UUID().uuidString)")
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
    network.context.keychain = R5PrimeKeychain(accepted: "isPrimeSafe_" + (input["prime"] as! String))
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    let requests = Atomic<[[String]]>(value: [])
    for (method, reply) in input["replies"] as! [String: String] {
        let data = r5PrimeData(reply)
        engine.route(method) { payload in
            _ = requests.modify { $0 + [[method, method == "messages.sendEncryptedService" ? r5PrimeHex(payload.prefix(20)) : r5PrimeHex(payload)]] }
            return .value(data)
        }
    }
    let gA = MemoryBuffer(data: r5PrimeData(input["gA"]))
    let b = MemoryBuffer(data: r5PrimeData(input["b"]))
    let rekey = input["op"] as! String == "acceptKey"
    let embedded: SecretChatEmbeddedState
    var keys: [SecretChatKey] = []
    let contents: SecretChatOutgoingOperationContents
    if rekey {
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: .layer144, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: SecretChatRekeySessionState(id: 22, data: .accepting), baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
        keys = [SecretChatKey(fingerprint: 5, key: MemoryBuffer(data: Data(repeating: 3, count: 256)), validity: .indefinite, useCount: 0)]
        contents = .pfsAcceptKey(layer: .layer144, actionGloballyUniqueId: 11, rekeySessionId: 22, gA: gA, b: b)
    } else {
        embedded = .handshake(.accepting)
        contents = .initialHandshakeAccept(gA: gA, accessHash: 4007, b: b)
    }
    let state = SecretChatState(role: .participant, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: nil)
    _ = try host.first(postbox.transaction { transaction -> Void in
        let peer = TelegramSecretChat(id: r5PrimePeer, creationDate: 1, regularPeerId: PeerId(77), accessHash: 4007, role: state.role, embeddedState: state.embeddedState.peerState, messageAutoremoveTimeout: nil)
        updatePeersCustom(transaction: transaction, peers: [host.fixtureUser(77), peer], update: { _, updated in updated })
        transaction.setPeerChatState(r5PrimePeer, state: state)
        transaction.operationLogAddEntry(peerId: r5PrimePeer, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: contents, mutable: true, delivered: false))
    })
    let done = DispatchSemaphore(value: 0)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    let disposable = managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: PeerId(1000), mode: .standaloneComplete(peerId: r5PrimePeer)).start(completed: {
        done.signal()
    })
    var output: [String: Any] = ["completed": done.wait(timeout: .now() + 20) == .success]
    disposable.dispose()
    _ = try host.first(postbox.transaction { transaction -> Void in
        let state = transaction.getPeerChatState(r5PrimePeer) as! SecretChatState
        if case let .sequenceBasedLayer(sequence) = state.embeddedState, let session = sequence.rekeyState, case let .accepted(key, fingerprint) = session.data {
            output["rekey"] = [session.id, key.length, r5PrimeHex(key.makeData()), fingerprint] as [Any]
        }
        output["keys"] = state.keychain.keys.map { [$0.fingerprint, $0.key.length, r5PrimeHex($0.key.makeData())] as [Any] }
    })
    output["requests"] = requests.with { $0 }
    return output
}
#endif
