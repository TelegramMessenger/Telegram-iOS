#if RUST_REFERENCE
import CryptoKit
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Z5StandaloneFields = [String: Any]

private func z5StandaloneInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func z5StandaloneInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func z5StandaloneBytes(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func z5StandaloneTempRoot() -> URL {
    ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
}

private final class Z5AckEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    private let inner: ScriptedEngine
    let acknowledged = Atomic<[String]>(value: [])

    init(inner: ScriptedEngine) {
        self.inner = inner
    }

    var kind: NetworkEngineKind { inner.kind }
    var datacenterId: Int { inner.datacenterId }
    var requestService: NetworkEngineRequestService { self }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        if let method = request.shortMetadata.functionName, let callback = request.acknowledged {
            _ = acknowledged.modify { $0 + [method] }
            callback()
            request.progress?(0.5, 4096)
        }
        return inner.add(request)
    }
}

private func z5StandaloneMd5(_ data: Data) -> Data {
    Data(Insecure.MD5.hash(data: data))
}

private func z5StandaloneObserve<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, event: @escaping (T) -> Any, error: @escaping (E) -> Any) throws -> Z5StandaloneFields {
    let values = Atomic<[Any]>(value: [])
    let failure = Atomic<Any?>(value: nil)
    let completed = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [event(value)] }
    } |> mapError { err -> E in
        _ = failure.swap(error(err))
        return err
    })
    return ["completed": completed, "values": values.with { $0 }, "error": failure.with { $0 } ?? NSNull()]
}

private func z5StandaloneAction(_ fields: Z5StandaloneFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    switch fields["op"] as! String {
    case "send":
        var media: StandaloneMedia?
        if let value = fields["media"] as? Z5StandaloneFields {
            if value["type"] as! String == "image" {
                media = .image(z5StandaloneBytes(value["bytes"]))
            } else {
                media = .file(data: z5StandaloneBytes(value["bytes"]), mimeType: value["mime"] as! String, attributes: [.FileName(fileName: value["name"] as! String)])
            }
        }
        var attributes: [MessageAttribute] = []
        if let unique = fields["unique"] as? NSNumber {
            attributes.append(OutgoingMessageInfoAttribute(uniqueId: unique.int64Value, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil))
        }
        let signal = standaloneSendMessage(account: account, peerId: PeerId(z5StandaloneInt(fields["peer"])), text: fields["text"] as! String, attributes: attributes, media: media, replyToMessageId: nil, threadId: (fields["thread"] as? NSNumber)?.int32Value)
        return try z5StandaloneObserve(signal, host: host, event: { $0 }, error: { String(describing: $0) })
    case "ackBatch":
        let ackEngine = Z5AckEngine(inner: engine)
        let directory = z5StandaloneTempRoot().appendingPathComponent("z5-ack-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let network = Network.makeForTesting(engine: ackEngine, basePath: directory.path, encryptionProvider: SessionContractEncryptionProvider())
        let message = StandaloneSendEnqueueMessage(content: .text(text: StandaloneSendEnqueueMessage.Text(string: fields["text"] as! String, entities: [])), replyToMessageId: nil)
        let signal = standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox, network: network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods, peerId: PeerId(z5StandaloneInt(fields["peer"])), threadId: nil, messages: [message])
        var output = try z5StandaloneObserve(signal, host: host, event: { status in
            switch status {
            case let .progress(progress): return ["progress", progress] as [Any]
            case .done: return ["done"]
            }
        }, error: { err in
            ["peer": err.peerId.toInt64(), "reason": err.reason.map { String(describing: $0) as Any } ?? NSNull()] as Z5StandaloneFields
        })
        output["acknowledged"] = ackEngine.acknowledged.with { $0 }
        return output
    case "uploadStandaloneImage":
        let signal = standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: PeerId(z5StandaloneInt(fields["peer"])), text: "", source: .data(z5StandaloneBytes(fields["bytes"])), dimensions: PixelDimensions(width: 10, height: 20))
        return try z5StandaloneObserve(signal, host: host, event: { event in
            switch event {
            case let .progress(p): return ["progress", p] as [Any]
            case .result: return ["result"]
            }
        }, error: { String(describing: $0) })
    case "uploadToCloud":
        let data = z5StandaloneBytes(fields["bytes"])
        let fileId = z5StandaloneInt(fields["fileId"])
        let resource = LocalFileMediaResource(fileId: fileId)
        let tmpPath = account.basePath + "/z5-res-\(UUID().uuidString)"
        try data.write(to: URL(fileURLWithPath: tmpPath))
        account.postbox.mediaBox.moveResourceData(resource.id, fromTempPath: tmpPath)
        account.postbox.mediaBox.dataQueue.sync {}
        let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: fileId), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        if fields["seedNonCloudCache"] as? Bool == true {
            let key = CachedSentMediaReferenceKey.image(hash: z5StandaloneMd5(data))
            _ = try host.first(account.postbox.transaction { transaction -> Void in
                storeCachedSentMediaReference(transaction: transaction, key: key, media: image)
            })
        }
        let peerId: PeerId
        if let secretId = fields["secret"] as? NSNumber {
            peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(secretId.int64Value))
        } else {
            peerId = PeerId(z5StandaloneInt(fields["peer"]))
        }
        let signal = uploadMediaToCloud(network: account.network, postbox: account.postbox, messageMediaPreuploadManager: account.messageMediaPreuploadManager, peerId: peerId, media: image)
        return try z5StandaloneObserve(signal, host: host, event: { event in
            switch event {
            case let .progress(p): return ["progress", p] as [Any]
            case let .done(media):
                if let img = media as? TelegramMediaImage, case let .cloud(imageId, accessHash, _) = img.reference {
                    return ["done", imageId, accessHash] as [Any]
                }
                return ["done", "other"]
            }
        }, error: { String(describing: $0) })
    default:
        return NSNull()
    }
}

func observeLinkedZ5Standalone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Z5StandaloneFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as! [NSNumber]).map { $0.int64Value }, in: account)
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let message = value as? String { return .error(message) }
                return .value(z5StandaloneBytes(value))
            })
        }
        let trace = try (input["actions"] as! [Z5StandaloneFields]).map {
            try z5StandaloneAction($0, account: account, engine: engine, host: host)
        }
        result["trace"] = trace
        let methods = input["methods"] as! [String]
        result["payloads"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
