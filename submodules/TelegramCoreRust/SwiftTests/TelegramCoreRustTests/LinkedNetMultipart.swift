#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedMultipartLog {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: Any) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    func take() -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private func linkedMultipartRuns(_ data: Data) -> [[Int]] {
    var runs: [[Int]] = []
    for byte in data {
        if let last = runs.last, last[0] == Int(byte) {
            runs[runs.count - 1][1] += 1
        } else {
            runs.append([Int(byte), 1])
        }
    }
    return runs.count > 32 ? [Array(data).map { Int($0) }] : runs
}

private func linkedMultipartIntervals(_ value: Any) -> [(Range<Int64>, MediaBoxFetchPriority)] {
    return (value as! [[Any]]).map { item in
        let lower = (item[0] as! NSNumber).int64Value
        let upper = (item[1] as? NSNumber)?.int64Value ?? Int64.max
        return (lower ..< upper, MediaBoxFetchPriority(rawValue: Int32(item[2] as! Int))!)
    }
}

private func linkedMultipartReply(_ value: Any) -> ScriptedEngine.Reply {
    if let text = value as? String {
        return .error(text)
    }
    if let bytes = value as? [UInt8] {
        return .value(Data(bytes))
    }
    let value = value as! [String: Any]
    return .after(DispatchGroup(), delay: .milliseconds(value["delay"] as! Int), Data(value["bytes"] as! [UInt8]))
}

private func linkedMultipartResource(_ value: Any) -> TelegramMediaResource {
    let spec = value as! [Any]
    switch spec[0] as! String {
    case "avatar":
        return CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: (spec[1] as? NSNumber)?.int64Value, sizeSpec: spec[2] as! String == "small" ? .small : .fullSize, volumeId: nil, localId: nil)
    case "thumb":
        return CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: (spec[1] as? NSNumber)?.int32Value, volumeId: nil, localId: nil)
    case "web":
        return WebFileReferenceMediaResource(url: spec[1] as! String, size: (spec[2] as! NSNumber).int64Value, accessHash: (spec[3] as! NSNumber).int64Value)
    case "document":
        return CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: nil, fileReference: Data([1]), fileName: nil)
    default:
        return LocalFileMediaResource(fileId: 1)
    }
}

private func linkedMultipartPeer(_ value: Any) -> PeerReference {
    let spec = value as! [Any]
    return .user(id: (spec[1] as! NSNumber).int64Value, accessHash: (spec[2] as! NSNumber).int64Value)
}

private func linkedMultipartReference(_ spec: [String: Any], resource: TelegramMediaResource) -> MediaResourceReference {
    switch spec["kind"] as! String {
    case "avatar":
        return .avatar(peer: linkedMultipartPeer(spec["peer"]!), resource: resource)
    case "author":
        let peer = linkedMultipartPeer(spec["peer"]!)
        let author = (spec["author"] as? [Any]).map(linkedMultipartPeer)
        return .messageAuthorAvatar(message: MessageReference(content: .message(peer: peer, author: author, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 8), timestamp: 100, incoming: true, secret: false, threadId: nil)), resource: resource)
    case "pack":
        return .stickerPackThumbnail(stickerPack: .id(id: 600, accessHash: 601), resource: resource)
    case "story":
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
        return .media(media: .story(peer: .user(id: 55, accessHash: 56), id: 3, media: file), resource: resource)
    default:
        return .standalone(resource: resource)
    }
}

func observeLinkedNetMultipart(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let log = LinkedMultipartLog()
        let intervals = Promise<[(Range<Int64>, MediaBoxFetchPriority)]>()
        let revalidation = MediaReferenceRevalidationContext()
        var fetch: Disposable?
        defer { fetch?.dispose() }
        func settle(_ seconds: Double) throws {
            Thread.sleep(forTimeInterval: seconds)
            _ = try host.first(account.postbox.transaction { _ in true })
        }
        func wait(_ predicate: () -> Bool) throws {
            let deadline = Date().addingTimeInterval(20)
            while !predicate() {
                if Date() > deadline {
                    log.add("timeout")
                    return
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            try settle(0.15)
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "start":
                let spec = a[1] as! [String: Any]
                let resource = linkedMultipartResource(spec["resource"]!)
                let parameters = (spec["info"] as? [String: Any]).map { info -> MediaResourceFetchParameters in
                    let fetchInfo: MediaResourceFetchInfo?
                    switch info["kind"] as! String {
                    case "helperResource":
                        fetchInfo = resourceFetchInfo(resource: resource)
                    case "helperReference":
                        fetchInfo = resourceFetchInfo(reference: .avatar(peer: linkedMultipartPeer(info["peer"]!), resource: resource))
                    default:
                        fetchInfo = TelegramCloudMediaResourceFetchInfo(reference: linkedMultipartReference(info, resource: resource), preferBackgroundReferenceRevalidation: false, continueInBackground: false)
                    }
                    return MediaResourceFetchParameters(tag: nil, info: fetchInfo, location: nil, contentType: 0, isRandomAccessAllowed: true)
                }
                let size = (spec["size"] as? NSNumber)?.int64Value
                intervals.set(.single(linkedMultipartIntervals(spec["intervals"]!)))
                let signal: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>
                if spec["standalone"] != nil {
                    signal = standaloneMultipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters)
                } else {
                    let key = (spec["key"] as? [UInt8]).map { SecretFileEncryptionKey(aesKey: Data($0), aesIv: Data(spec["iv"] as! [UInt8])) }
                    signal = multipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, mediaReferenceRevalidationContext: (spec["revalidate"] as? Bool ?? true) ? revalidation : nil, networkStatsContext: nil, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters, encryptionKey: key, decryptedSize: (spec["decryptedSize"] as? NSNumber)?.int64Value)
                }
                fetch = signal.start(next: { result in
                    switch result {
                    case .reset:
                        log.add(["reset"])
                    case let .resourceSizeUpdated(value):
                        log.add(["size", value] as [Any])
                    case let .dataPart(offset, data, _, _):
                        log.add(["data", offset, data.count, linkedMultipartRuns(data)] as [Any])
                    default:
                        log.add(["other"])
                    }
                }, error: { _ in
                    log.add(["error"])
                }, completed: {
                    log.add(["completed"])
                })
            case "intervals":
                intervals.set(.single(linkedMultipartIntervals(a[1])))
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(linkedMultipartReply))
            case "awaitRequests":
                try wait { engine.payloads(a[1] as! String).count >= a[2] as! Int }
            case "awaitEvents":
                try wait { log.count >= a[1] as! Int }
            case "settle":
                try settle(a[1] as! Double)
            case "events":
                trace.append(log.take())
            case "requests":
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count":
                trace.append(engine.payloads(a[1] as! String).count)
            case "dispose":
                fetch?.dispose()
                fetch = nil
                try settle(0.1)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
