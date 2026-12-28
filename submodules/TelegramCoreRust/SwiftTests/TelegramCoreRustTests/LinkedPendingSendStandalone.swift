#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias StandaloneFields = [String: Any]

private func standaloneBytes(_ value: Any?) throws -> Data {
    guard let bytes = value as? [NSNumber] else { throw CocoaError(.fileReadCorruptFile) }
    return Data(bytes.map { $0.uint8Value })
}

private func standaloneNumber(_ value: Any?) throws -> Int64 {
    guard let number = value as? NSNumber else { throw CocoaError(.fileReadCorruptFile) }
    return number.int64Value
}

private func standaloneResource(_ fields: StandaloneFields) throws -> TelegramMediaResource {
    if let reference = fields["reference"] as? NSNumber {
        return LocalFileReferenceMediaResource(localFilePath: try standaloneString(fields["path"]), randomId: reference.int64Value,
            size: (fields["size"] as? NSNumber)?.int64Value)
    }
    return LocalFileMediaResource(fileId: try standaloneNumber(fields["local"]))
}

private func standaloneString(_ value: Any?) throws -> String {
    guard let value = value as? String else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func standaloneMedia(_ fields: StandaloneFields) throws -> Media {
    let id = try standaloneNumber(fields["id"])
    switch try standaloneString(fields["kind"]) {
    case "image":
        let representations = fields["empty"] != nil ? [] : [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 160),
            resource: try standaloneResource(fields), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: representations,
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "file":
        var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: "a.bin")]
        if fields["large"] != nil {
            attributes.append(.hintFileIsLarge)
        }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id),
            partialReference: fields["partial"] != nil ? .savedGif : nil, resource: try standaloneResource(fields),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-fixture",
            size: (fields["declared"] as? NSNumber)?.int64Value, attributes: attributes, alternativeRepresentations: [])
    case "map":
        return TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)
    default:
        throw CocoaError(.coderInvalidValue)
    }
}

private func standaloneKey(_ key: SecretFileEncryptionKey) -> [Int] {
    return [key.aesKey.count, key.aesIv.count]
}

private func standaloneSnapshot(_ media: Media?) -> Any {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.representations.map { representation -> Any in
            if let secret = representation.resource as? SecretFileMediaResource {
                return [representation.dimensions.width, representation.dimensions.height, secret.fileId, secret.accessHash,
                    secret.containerSize as Any? ?? NSNull(), secret.decryptedSize, secret.datacenterId, standaloneKey(secret.key)] as [Any]
            }
            return [representation.dimensions.width, representation.dimensions.height, String(describing: type(of: representation.resource))] as [Any]
        }] as [Any]
    }
    if let file = media as? TelegramMediaFile {
        var resource: Any = String(describing: type(of: file.resource))
        if let secret = file.resource as? SecretFileMediaResource {
            resource = [secret.fileId, secret.accessHash, secret.containerSize as Any? ?? NSNull(), secret.decryptedSize, secret.datacenterId,
                standaloneKey(secret.key)] as [Any]
        }
        return ["file", file.fileId.namespace, file.mimeType, file.size as Any? ?? NSNull(), file.attributes.count, resource] as [Any]
    }
    return NSNull()
}

private func standaloneEvents(_ signal: Signal<StandaloneUploadMediaEvent, StandaloneUploadMediaError>, host: OfflineAccountCase) throws -> [Any] {
    let events = Atomic<[Any]>(value: [])
    let observed = signal |> beforeNext { value in
        switch value {
        case .progress:
            break
        case let .result(result):
            switch result {
            case let .media(reference):
                _ = events.modify { $0 + [["result", standaloneSnapshot(reference.media)] as [Any]] }
            }
        }
    } |> mapError { error -> StandaloneUploadMediaError in
        _ = events.modify { $0 + [["error"]] }
        return error
    }
    _ = try host.terminal(observed)
    return events.with { $0 }
}

private func standaloneStore(_ fields: StandaloneFields, _ postbox: Postbox) throws {
    let resource = try standaloneResource(fields)
    let data = try (fields["fill"] as? NSNumber).map { Data(repeating: 7, count: $0.intValue) } ?? standaloneBytes(fields["bytes"])
    postbox.mediaBox.storeResourceData(resource.id, data: data, synchronous: true)
}

func observeLinkedPendingSendStandalone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: StandaloneFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
        let secrets = (input["secrets"] as? [[NSNumber]] ?? []).map { row -> Peer in
            TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(row[0].int64Value)),
                creationDate: 100, regularPeerId: PeerId(row[1].int64Value), accessHash: row[0].int64Value + 5000, role: .creator,
                embeddedState: .active, messageAutoremoveTimeout: nil)
        }
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: secrets, update: { _, updated in updated })
        })
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            network.enqueue(method, try replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(try standaloneBytes(value))
            })
        }
        let slowParts = (input["slowPart"] as? [NSNumber]).map { Data($0.map { $0.uint8Value }) }
        if input["accept"] != nil || slowParts != nil {
            for method in ["upload.saveFilePart", "upload.saveBigFilePart"] {
                network.route(method) { payload in
                    let accepted = Data([0xb5, 0x75, 0x72, 0x99])
                    if let slowParts = slowParts, payload.range(of: slowParts) != nil {
                        return .after(DispatchGroup(), delay: .milliseconds(400), accepted)
                    }
                    return .value(accepted)
                }
            }
        }
        var trace: [Any] = []
        for row in input["actions"] as! [StandaloneFields] {
            let peerId: PeerId
            if let secret = row["secret"] as? NSNumber {
                peerId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(secret.int64Value))
            } else {
                peerId = PeerId((row["peer"] as? NSNumber)?.int64Value ?? 0)
            }
            switch try standaloneString(row["op"]) {
            case "store":
                try standaloneStore(row, account.postbox)
            case "cloud":
                let media = try standaloneMedia(row["media"] as! StandaloneFields)
                let states = Atomic<[Any]>(value: [])
                let signal = account.messageMediaPreuploadManager.mediaSignal(network: account.network, postbox: account.postbox, peerId: peerId,
                    media: media, forceReupload: false)
                _ = try host.terminal(signal |> beforeNext { state in
                    switch state {
                    case .progress:
                        break
                    case let .done(uploaded):
                        _ = states.modify { $0 + [["done", standaloneSnapshot(uploaded._asMedia())] as [Any]] }
                    case .failed:
                        _ = states.modify { $0 + [["failed"]] }
                    }
                } |> castError(StandaloneUploadMediaError.self))
                trace.append(states.with { $0 })
            case "image":
                let signal = standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: peerId, text: "",
                    source: .data(try standaloneBytes(row["bytes"])), dimensions: PixelDimensions(width: 11, height: 12))
                trace.append(try standaloneEvents(signal, host: host))
            case "file":
                let signal = standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: peerId, text: "",
                    source: .data(try standaloneBytes(row["bytes"])), thumbnailData: try (row["thumbnail"] as? [NSNumber]).map { _ in try standaloneBytes(row["thumbnail"]) },
                    mimeType: "application/x-fixture", attributes: [.FileName(fileName: "a.bin")], hintFileIsLarge: false)
                trace.append(try standaloneEvents(signal, host: host))
            default:
                throw CocoaError(.coderInvalidValue)
            }
        }
        var requests: [String: [[Int]]] = [:]
        var counts: [String: Int] = [:]
        for method in ["upload.saveFilePart", "upload.saveBigFilePart", "messages.uploadMedia", "messages.uploadEncryptedFile"] {
            let payloads = network.payloads(method)
            counts[method] = payloads.count
            if method.hasPrefix("messages.") {
                requests[method] = payloads.map { $0.map { Int($0) } }
            }
        }
        result = ["trace": trace, "requests": requests, "counts": counts]
    }
    return result
}
#endif
