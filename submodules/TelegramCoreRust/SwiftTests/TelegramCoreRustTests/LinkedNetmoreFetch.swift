#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedNetmoreFetch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = LinkedNetmoreLog()
        let speed = network.networkSpeedLimitedEvents.start(next: { event in
            if case let .download(.message(id)) = event {
                log.add(["speed", "download", id.peerId.toInt64(), id.id] as [Any])
            } else {
                log.add(["speed", "other"])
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
                let resource: TelegramMediaResource = spec["resource"] as? String == "local" ? LocalFileMediaResource(fileId: 5) : CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: size, fileReference: nil, fileName: nil)
                let location = (spec["message"] as? [Int]).map { value -> MediaResourceStorageLocation in
                    let peerId = PeerId(Int64(value[0]))
                    return MediaResourceStorageLocation(peerId: peerId, messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(value[1])))
                }
                let parameters = MediaResourceFetchParameters(tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: .standalone(resource: resource), preferBackgroundReferenceRevalidation: false, continueInBackground: false), location: location, contentType: 0, isRandomAccessAllowed: true)
                let key = (spec["key"] as? [Int]).map { value in
                    SecretFileEncryptionKey(aesKey: Data(value.map { UInt8($0) }), aesIv: Data((spec["iv"] as! [Int]).map { UInt8($0) }))
                }
                intervals.set(.single(linkedNetmoreIntervals(spec["intervals"]!)))
                let signal = multipartFetchV2(accountPeerId: account.peerId, postbox: account.postbox, network: network, mediaReferenceRevalidationContext: revalidation, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters, encryptionKey: key, decryptedSize: (spec["decryptedSize"] as? NSNumber)?.int64Value, continueInBackground: false, useMainConnection: false)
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
            case "await":
                if !engine.wait(a[1] as! String, count: a[2] as! Int) {
                    trace.append("timeout waiting for \(a[1]) \(a[2])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "reply":
                let data = linkedNetmoreBytes(a[3])
                for index in a[2] as! [Int] {
                    if !engine.succeed(a[1] as! String, index, data) {
                        trace.append("no usable request \(a[1]) \(index)")
                    }
                }
            case "fail":
                if !engine.fail(a[1] as! String, a[2] as! Int, code: a[3] as! Int, text: a[4] as! String) {
                    trace.append("no request \(a[1]) \(a[2])")
                }
            case "flood":
                trace.append(engine.floodWait(a[1] as! String, a[2] as! Int, seconds: a[3] as! Int, text: a[4] as! String))
            case "serverDelay":
                Thread.sleep(forTimeInterval: Double(a[1] as! Int) / 1000.0)
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
                _ = try host.first(account.postbox.transaction { _ in true })
            case "count":
                trace.append(engine.count(a[1] as! String))
            case "events":
                trace.append(log.take())
            case "parts":
                trace.append(engine.payloads(a[1] as! String).map { payload -> [Int64] in
                    let tail = [UInt8](payload.suffix(12))
                    func number(_ range: Range<Int>) -> Int64 {
                        return tail[range].reversed().reduce(0, { $0 << 8 | Int64($1) })
                    }
                    return [number(0 ..< 8), number(8 ..< 12)]
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
