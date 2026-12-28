#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func outHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func outData(_ hex: String) -> Data {
    var result = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        result.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return result
}

private func outInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func outInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func outKey(_ seed: Int64) -> Data {
    Data((0 ..< 256).map { UInt8(truncatingIfNeeded: Int(seed) + $0 * 7) })
}

private func outPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(id))
}

private func outState(_ chat: [String: Any]) -> SecretChatState {
    let keys = (chat["keys"] as! [[Any]]).map { fields -> SecretChatKey in
        let validity: SecretChatKeyValidity
        if fields[2] is NSNull {
            validity = .indefinite
        } else {
            validity = .sequenceBasedIndexRange(fromCanonicalIndex: outInt32(fields[2]))
        }
        return SecretChatKey(fingerprint: outInt(fields[0]), key: MemoryBuffer(data: outKey(outInt(fields[1]))), validity: validity, useCount: outInt32(fields[3]))
    }
    let embedded: SecretChatEmbeddedState
    switch chat["state"] as! String {
    case "basic": embedded = .basicLayer
    case "handshake": embedded = .handshake(.accepting)
    case "terminated": embedded = .terminated
    default:
        let top = chat["top"] is NSNull ? nil : outInt32(chat["top"])
        embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: outInt32(chat["layer"]))!, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: outInt32(chat["baseIn"]), baseOutgoingOperationIndex: outInt32(chat["baseOut"]), topProcessedCanonicalIncomingOperationIndex: top))
    }
    return SecretChatState(role: (chat["role"] as! String) == "creator" ? .creator : .participant, embeddedState: embedded, keychain: SecretChatKeychain(keys: keys), keyFingerprint: nil, messageAutoremoveTimeout: nil)
}

private func outOperation(_ fields: [String: Any], messages: [MessageId]) -> SecretChatOutgoingOperationContents {
    let action = fields["action"].map(outInt) ?? 0
    let layer = SecretChatLayer(rawValue: outInt32(fields["layer"]))!
    let sequenced = SecretChatSequenceBasedLayer(rawValue: layer.rawValue)
    let ids = (fields["ids"] as? [NSNumber])?.map { $0.int64Value } ?? []
    let session = fields["session"].map(outInt) ?? 0
    switch fields["op"] as! String {
    case "delete": return .deleteMessages(layer: layer, actionGloballyUniqueId: action, globallyUniqueIds: ids)
    case "screenshot": return .screenshotMessages(layer: layer, actionGloballyUniqueId: action, globallyUniqueIds: ids, messageId: messages[Int(outInt(fields["message"]))])
    case "clear": return .clearHistory(layer: layer, actionGloballyUniqueId: action)
    case "resend": return .resendOperations(layer: sequenced!, actionGloballyUniqueId: action, fromSeqNo: outInt32(fields["from"]), toSeqNo: outInt32(fields["to"]))
    case "report": return .reportLayerSupport(layer: layer, actionGloballyUniqueId: action, layerSupport: outInt32(fields["support"]))
    case "commit": return .pfsCommitKey(layer: sequenced!, actionGloballyUniqueId: action, rekeySessionId: session, keyFingerprint: outInt(fields["fingerprint"]))
    case "abort": return .pfsAbortSession(layer: sequenced!, actionGloballyUniqueId: action, rekeySessionId: session)
    case "noop": return .noop(layer: sequenced!, actionGloballyUniqueId: action)
    case "read": return .readMessagesContent(layer: layer, actionGloballyUniqueId: action, globallyUniqueIds: ids)
    default: return .setMessageAutoremoveTimeout(layer: layer, actionGloballyUniqueId: action, timeout: outInt32(fields["timeout"]), messageId: messages[Int(outInt(fields["message"]))])
    }
}

private func outName(_ contents: SecretChatOutgoingOperationContents) -> String {
    switch contents {
    case .deleteMessages: return "delete"
    case .screenshotMessages: return "screenshot"
    case .clearHistory: return "clear"
    case .resendOperations: return "resend"
    case .reportLayerSupport: return "report"
    case .pfsCommitKey: return "commit"
    case .pfsAbortSession: return "abort"
    case .noop: return "noop"
    case .readMessagesContent: return "read"
    case .setMessageAutoremoveTimeout: return "ttl"
    default: return "other"
    }
}

private func outSent(method: String, payload: Data, keys: [[Any]], role: String) -> [String: Any] {
    let bytes = [UInt8](payload)
    var offset = method == "messages.sendEncryptedService" ? 28 : 32
    let head = payload.prefix(offset)
    var length = Int(bytes[offset])
    var prefix = 1
    if length == 254 {
        length = Int(bytes[offset + 1]) | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3]) << 16
        prefix = 4
    }
    let data = Data(bytes[(offset + prefix) ..< (offset + prefix + length)])
    offset += prefix + length
    offset += (4 - (prefix + length) % 4) % 4
    var fingerprint: Int64 = 0
    for index in 0 ..< 8 {
        fingerprint |= Int64(bitPattern: UInt64(data[index]) << UInt64(index * 8))
    }
    var result: [String: Any] = ["method": method, "head": outHex(head), "fingerprint": fingerprint, "tail": outHex(Data(bytes[offset...]))]
    if let fields = keys.first(where: { outInt($0[0]) == fingerprint }) {
        let key = SecretChatKey(fingerprint: fingerprint, key: MemoryBuffer(data: outKey(outInt(fields[1]))), validity: .indefinite, useCount: 0)
        let receiver: SecretChatRole = role == "creator" ? .participant : .creator
        for (name, mode) in [("v2", SecretChatEncryptionMode.v2(role: receiver)), ("v1", SecretChatEncryptionMode.v1)] {
            if let plain = withDecryptedMessageContents(parameters: SecretChatEncryptionParameters(key: key, mode: mode), data: MemoryBuffer(data: data)) {
                result["mode"] = name
                result["plain"] = outHex(plain.makeData())
                break
            }
        }
    }
    return result
}

private func outWithPostbox(host: OfflineAccountCase, _ body: (Postbox, Network, ScriptedEngine) throws -> Void) throws {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secret-out-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let engine = ScriptedEngine()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
    defer {
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(postbox, network, engine)
}

func observeLinkedSecretOutActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [String: Any] = [:]
    try outWithPostbox(host: host) { postbox, network, engine in
        let chat = input["chat"] as! [String: Any]
        let peerId = outPeerId(7)
        let userId = PeerId(77)
        let replies = Atomic<[String: [[String: Any]]]>(value: input["replies"] as! [String: [[String: Any]]])
        let sent = Atomic<[(String, Data)]>(value: [])
        for method in ["messages.sendEncrypted", "messages.sendEncryptedFile", "messages.sendEncryptedService"] {
            engine.route(method) { payload in
                _ = sent.modify { $0 + [(method, payload)] }
                var reply: [String: Any]?
                _ = replies.modify { all in
                    var all = all
                    if var queue = all[method], !queue.isEmpty {
                        reply = queue.removeFirst()
                        all[method] = queue
                    }
                    return all
                }
                if let value = reply?["ok"] as? String {
                    return .value(outData(value))
                }
                return .error((reply?["error"] as? String) ?? "UNSCRIPTED")
            }
        }
        let messageSpecs = input["messages"] as! [[String: Any]]
        let operations = input["ops"] as! [[String: Any]]
        var messageIds: [MessageId] = []
        _ = try host.first(postbox.transaction { transaction -> Void in
            updatePeersCustom(transaction: transaction, peers: [host.fixtureUser(77)], update: { _, updated in updated })
            if chat["peer"] as! Bool {
                let peer = TelegramSecretChat(id: peerId, creationDate: 1, regularPeerId: userId, accessHash: 4007, role: (chat["role"] as! String) == "creator" ? .creator : .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            }
            if chat["chatState"] as! Bool {
                transaction.setPeerChatState(peerId, state: outState(chat))
            }
            if let readUpTo = chat["readUpTo"] as? NSNumber {
                let index = MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: Int32.max), timestamp: readUpTo.int32Value)
                transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Local: .indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: peerId), maxOutgoingReadIndex: index, count: 0, markedUnread: false)]])
            }
            for spec in messageSpecs {
                let globalId = outInt(spec["gid"])
                var attributes: [MessageAttribute] = []
                if let timeout = spec["autoremove"] as? NSNumber {
                    attributes.append(AutoremoveTimeoutMessageAttribute(timeout: timeout.int32Value, countdownBeginTime: nil))
                }
                let forward = (spec["forward"] as! Bool) ? StoreMessageForwardInfo(authorId: userId, sourceId: nil, sourceMessageId: nil, date: 5, authorSignature: "sig", psaType: nil, flags: []) : nil
                let ids = transaction.addMessages([StoreMessage(peerId: peerId, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: globalId, groupingKey: nil, threadId: nil, timestamp: outInt32(spec["time"]), flags: [.Unsent, .Sending], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: PeerId(1000), text: spec["text"] as! String, attributes: attributes, media: [])], location: .Random)
                messageIds.append(ids[globalId]!)
            }
            for fields in operations {
                let contents = outOperation(fields, messages: messageIds)
                transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretOutgoing, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SecretChatOutgoingOperation(contents: contents, mutable: fields["mutable"] as? Bool ?? true, delivered: fields["delivered"] as! Bool))
            }
        })
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let signal = managedSecretChatOutgoingOperations(auxiliaryMethods: auxiliary, postbox: postbox, network: network, accountPeerId: PeerId(1000), mode: .standaloneComplete(peerId: peerId))
        let completed = Atomic<Bool>(value: false)
        let done = DispatchSemaphore(value: 0)
        let disposable = signal.start(completed: {
            _ = completed.swap(true)
            done.signal()
        })
        if input["stuck"] as! Bool {
            var taken = false
            while !taken {
                taken = try host.first(postbox.transaction { transaction -> Bool in
                    var result = false
                    transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing) { entry in
                        result = (entry.contents as? SecretChatOutgoingOperation)?.mutable == false
                        return false
                    }
                    return result
                })
            }
            _ = done.wait(timeout: .now() + 0.2)
        } else {
            _ = done.wait(timeout: .now() + 10)
        }
        disposable.dispose()
        output["completed"] = completed.with { $0 }
        let keys = chat["keys"] as! [[Any]]
        let role = chat["role"] as! String
        output["sent"] = sent.with { $0 }.map { outSent(method: $0.0, payload: $0.1, keys: keys, role: role) }
        _ = try host.first(postbox.transaction { transaction -> Void in
            var log: [[Any]] = []
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.SecretOutgoing) { entry in
                let operation = entry.contents as! SecretChatOutgoingOperation
                log.append([entry.tagLocalIndex, entry.mergedIndex != nil, operation.mutable, operation.delivered, outName(operation.contents)])
                return true
            }
            output["log"] = log
            output["messages"] = messageIds.map { id -> Any in
                guard let message = transaction.getMessage(id) else {
                    return NSNull()
                }
                var flags: [String] = []
                if message.flags.contains(.Unsent) { flags.append("unsent") }
                if message.flags.contains(.Sending) { flags.append("sending") }
                if message.flags.contains(.Failed) { flags.append("failed") }
                let countdown = message.attributes.compactMap { ($0 as? AutoremoveTimeoutMessageAttribute)?.countdownBeginTime }.first
                return [
                    "flags": flags, "time": message.timestamp, "text": message.text,
                    "countdown": countdown.map { $0 as Any } ?? NSNull(),
                    "forward": message.forwardInfo.map { [$0.author?.id.toInt64() ?? 0, Int64($0.date), $0.authorSignature ?? ""] as [Any] as Any } ?? NSNull()
                ]
            }
        })
    }
    return output
}
#endif
