#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedFetchLog {
    private let lock = NSLock()
    private var values: [Any] = []
    private var total = 0

    func add(_ value: Any) {
        lock.lock()
        values.append(value)
        total += 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    func take() -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private func linkedFetchRuns(_ data: Data) -> [[Int]] {
    var runs: [[Int]] = []
    for byte in data {
        if let last = runs.last, last[0] == Int(byte) {
            runs[runs.count - 1][1] += 1
        } else {
            runs.append([Int(byte), 1])
        }
    }
    return runs
}

private func linkedFetchIntervals(_ value: Any) -> [(Range<Int64>, MediaBoxFetchPriority)] {
    return (value as! [[Any]]).map { item in
        let lower = (item[0] as! NSNumber).int64Value
        let upper = (item[1] as? NSNumber)?.int64Value ?? Int64.max
        return (lower ..< upper, MediaBoxFetchPriority(rawValue: Int32(item[2] as! Int))!)
    }
}

private func linkedFetchReply(_ value: Any) -> ScriptedEngine.Reply {
    if let text = value as? String {
        return .error(text)
    }
    if let bytes = value as? [UInt8] {
        return .value(Data(bytes))
    }
    let value = value as! [String: Any]
    let group = DispatchGroup()
    return .after(group, delay: .milliseconds(value["delay"] as! Int), Data(value["bytes"] as! [UInt8]))
}

func observeLinkedNetFetch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let log = LinkedFetchLog()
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
                let size = (spec["size"] as? NSNumber)?.int64Value
                let reference = (spec["fileReference"] as? [UInt8]).map { Data($0) }
                let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: size, fileReference: reference, fileName: nil)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: size, attributes: [.Animated], alternativeRepresentations: [])
                let mediaReference: MediaResourceReference?
                switch spec["info"] as? String {
                case "standalone": mediaReference = .standalone(resource: resource)
                case "savedGif": mediaReference = .media(media: .savedGif(media: file), resource: resource)
                case "story": mediaReference = .media(media: .story(peer: .user(id: 55, accessHash: 66), id: 3, media: file), resource: resource)
                default: mediaReference = nil
                }
                let parameters = mediaReference.map { value in
                    MediaResourceFetchParameters(tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: value, preferBackgroundReferenceRevalidation: false, continueInBackground: false), location: nil, contentType: 0, isRandomAccessAllowed: true)
                }
                let key = (spec["key"] as? [UInt8]).map { SecretFileEncryptionKey(aesKey: Data($0), aesIv: Data(spec["iv"] as! [UInt8])) }
                intervals.set(.single(linkedFetchIntervals(spec["intervals"]!)))
                let signal = multipartFetchV2(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, mediaReferenceRevalidationContext: (spec["revalidate"] as? Bool ?? true) ? revalidation : nil, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters, encryptionKey: key, decryptedSize: (spec["decryptedSize"] as? NSNumber)?.int64Value, continueInBackground: false, useMainConnection: false)
                fetch = signal.start(next: { result in
                    switch result {
                    case .reset:
                        log.add(["reset"])
                    case let .resourceSizeUpdated(value):
                        log.add(["size", value] as [Any])
                    case let .dataPart(offset, data, range, complete):
                        log.add(["data", offset, range.lowerBound, range.upperBound, complete, linkedFetchRuns(data).count > 32 ? [Array(data).map { Int($0) }] : linkedFetchRuns(data)] as [Any])
                    default:
                        log.add(["other"])
                    }
                }, error: { _ in
                    log.add(["error"])
                })
            case "intervals": intervals.set(.single(linkedFetchIntervals(a[1])))
            case "reply": engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(linkedFetchReply))
            case "awaitRequests": try wait { engine.payloads(a[1] as! String).count >= a[2] as! Int }
            case "awaitEvents":
                let target = a[1] as! Int
                try wait { log.count >= target }
            case "settle": try settle(a[1] as! Double)
            case "events": trace.append(log.take())
            case "requests": trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count": trace.append(engine.payloads(a[1] as! String).count)
            case "dispose":
                fetch?.dispose()
                fetch = nil
                try settle(0.1)
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
