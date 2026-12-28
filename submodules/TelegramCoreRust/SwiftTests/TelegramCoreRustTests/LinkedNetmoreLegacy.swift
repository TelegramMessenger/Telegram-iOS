#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedNetmoreLegacy(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = LinkedNetmoreLog()
        let speed = network.networkSpeedLimitedEvents.start(next: { event in
            switch event {
            case .upload: log.add(["speed", "upload"])
            case let .download(subject):
                switch subject {
                case let .message(id): log.add(["speed", "download", id.peerId.toInt64(), id.id] as [Any])
                default: log.add(["speed", "download"])
                }
            }
        })
        let intervals = Promise<[(Range<Int64>, MediaBoxFetchPriority)]>()
        let revalidation = MediaReferenceRevalidationContext()
        var fetch: Disposable?
        defer {
            fetch?.dispose()
            speed.dispose()
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "start":
                let spec = a[1] as! [String: Any]
                let size = (spec["size"] as? NSNumber)?.int64Value
                let reference = (spec["fileReference"] as? [Int]).map { Data($0.map { UInt8($0) }) }
                let resource: TelegramMediaResource
                switch spec["resource"] as? String ?? "document" {
                case "web": resource = WebFileReferenceMediaResource(url: "https://fixture.invalid/a", size: size ?? 0, accessHash: 5)
                case "local": resource = LocalFileMediaResource(fileId: 5)
                default: resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: size, fileReference: reference, fileName: nil)
                }
                let attributes: [TelegramMediaFileAttribute]
                switch spec["info"] as? String {
                case "namedSticker": attributes = [.Sticker(displayText: "", packReference: .name("fixture"), maskData: nil)]
                case "numberedSticker": attributes = [.Sticker(displayText: "", packReference: .id(id: 1, accessHash: 2), maskData: nil)]
                default: attributes = [.Animated]
                }
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: size, attributes: attributes, alternativeRepresentations: [])
                let mediaReference: MediaResourceReference?
                switch spec["info"] as? String {
                case "namedSticker", "numberedSticker": mediaReference = .media(media: .standalone(media: file), resource: resource)
                case "savedGif": mediaReference = .media(media: .savedGif(media: file), resource: resource)
                case "standalone": mediaReference = .standalone(resource: resource)
                default: mediaReference = nil
                }
                let location = (spec["message"] as? [Int]).map { value -> MediaResourceStorageLocation in
                    let peerId = PeerId(Int64(value[0]))
                    return MediaResourceStorageLocation(peerId: peerId, messageId: value.count > 1 ? MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(value[1])) : nil)
                }
                let parameters = mediaReference.map { value in
                    MediaResourceFetchParameters(tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: value, preferBackgroundReferenceRevalidation: false, continueInBackground: false), location: location, contentType: 0, isRandomAccessAllowed: true)
                }
                intervals.set(.single(linkedNetmoreIntervals(spec["intervals"]!)))
                let signal = multipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: network, mediaReferenceRevalidationContext: revalidation, networkStatsContext: nil, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters)
                fetch = signal.start(next: { result in
                    switch result {
                    case .reset:
                        log.add(["reset"])
                    case let .resourceSizeUpdated(value):
                        log.add(["size", value] as [Any])
                    case let .dataPart(offset, data, _, _):
                        log.add(["data", offset, data.count, linkedNetmoreContent(data)] as [Any])
                    default:
                        log.add(["other"])
                    }
                }, error: { _ in
                    log.add(["error"])
                }, completed: {
                    log.add(["completed"])
                })
            case "intervals":
                intervals.set(.single(linkedNetmoreIntervals(a[1])))
            case "intervalsUntil":
                let deadline = Date().addingTimeInterval(20)
                while engine.count(a[2] as! String) < a[3] as! Int {
                    if Date() > deadline {
                        trace.append("timeout repeating intervals for \(a[2]) \(a[3])")
                        break
                    }
                    intervals.set(.single(linkedNetmoreIntervals(a[1])))
                    Thread.sleep(forTimeInterval: 0.05)
                }
            case "await":
                if !engine.wait(a[1] as! String, count: a[2] as! Int) {
                    trace.append("timeout waiting for \(a[1]) \(a[2])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "reply":
                if !engine.succeed(a[1] as! String, a[2] as! Int, linkedNetmoreBytes(a[3])) {
                    trace.append("no usable request \(a[1]) \(a[2])")
                }
            case "fail":
                if !engine.fail(a[1] as! String, a[2] as! Int, code: a[3] as! Int, text: a[4] as! String) {
                    trace.append("no request \(a[1]) \(a[2])")
                }
            case "flood":
                trace.append(engine.floodWait(a[1] as! String, a[2] as! Int, seconds: a[3] as! Int, text: a[4] as! String))
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
                _ = try host.first(account.postbox.transaction { _ in true })
            case "count":
                trace.append(engine.count(a[1] as! String))
            case "events":
                trace.append(log.take())
            case "requests":
                trace.append(engine.payloads(a[1] as! String).map { $0.map { Int($0) } })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
