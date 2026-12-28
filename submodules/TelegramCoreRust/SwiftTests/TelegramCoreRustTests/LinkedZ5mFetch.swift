#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func linkedZ5mFetchTail(_ payload: Data) -> [Int64] {
    let tail = [UInt8](payload.suffix(12))
    func number(_ range: Range<Int>) -> Int64 {
        return tail[range].reversed().reduce(0, { $0 << 8 | Int64($1) })
    }
    return [number(0 ..< 8), number(8 ..< 12)]
}

private func linkedZ5mFetchHex(_ data: Data) -> String {
    return data.map { String(format: "%02x", $0) }.joined()
}

func observeLinkedZ5mFetch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = LinkedNetmoreLog()
        let speed = network.networkSpeedLimitedEvents.start(next: { event in
            if case let .download(.message(id)) = event {
                log.add(["speed", id.peerId.toInt64(), id.id] as [Any])
            } else {
                log.add(["speed", "other"])
            }
        })
        let fetch = MetaDisposable()
        let probes = DisposableSet()
        var probeCount = 0
        defer {
            fetch.dispose()
            probes.dispose()
            speed.dispose()
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "start":
                let spec = a[1] as! [String: Any]
                let size = (spec["size"] as? NSNumber)?.int64Value
                let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: size, fileReference: nil, fileName: nil)
                let location = (spec["message"] as? [Int]).map { value -> MediaResourceStorageLocation in
                    let peerId = PeerId(Int64(value[0]))
                    return MediaResourceStorageLocation(peerId: peerId, messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(value[1])))
                }
                let parameters = MediaResourceFetchParameters(tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: .standalone(resource: resource), preferBackgroundReferenceRevalidation: false, continueInBackground: false), location: location, contentType: 0, isRandomAccessAllowed: true)
                let disposeOnData = spec["disposeOnData"] as? Bool ?? false
                let signal = multipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: network, mediaReferenceRevalidationContext: nil, networkStatsContext: nil, resource: resource, datacenterId: 2, size: size, intervals: .single(linkedNetmoreIntervals(spec["intervals"]!)), parameters: parameters)
                fetch.set(signal.start(next: { result in
                    switch result {
                    case let .resourceSizeUpdated(value):
                        log.add(["size", value] as [Any])
                    case let .dataPart(offset, data, _, _):
                        if disposeOnData {
                            fetch.dispose()
                        }
                        log.add(["data", offset, data.count, linkedZ5mFetchHex(data.prefix(8)), linkedZ5mFetchHex(data.suffix(8))] as [Any])
                    default:
                        log.add(["other"])
                    }
                }, error: { _ in
                    log.add(["error"])
                }, completed: {
                    log.add(["completed"])
                }))
            case "barrier":
                probeCount += 1
                let data = Api.functions.upload.saveFilePart(fileId: 1, filePart: 0, bytes: Buffer(data: Data()))
                probes.add(network.multiplexedRequestManager.request(to: .main(2), consumerId: 1, resourceId: nil, data: data, tag: nil, continueInBackground: false, expectedResponseSize: nil).start())
                if !engine.wait("upload.saveFilePart", count: probeCount) {
                    trace.append("timeout waiting for probe \(probeCount)")
                }
            case "await":
                if !engine.wait(a[1] as! String, count: a[2] as! Int) {
                    trace.append("timeout waiting for \(a[1]) \(a[2])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "awaitDisposed":
                for index in a[2] as! [Int] {
                    if !engine.waitDisposed(a[1] as! String, index: index) {
                        trace.append("timeout waiting for disposal of \(a[1]) \(index)")
                    }
                }
            case "isDisposed":
                trace.append(engine.disposedIndices(a[1] as! String).contains(a[2] as! Int))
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
            case "dispose":
                fetch.dispose()
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
            case "count":
                trace.append(engine.count(a[1] as! String))
            case "parts":
                trace.append(engine.payloads(a[1] as! String).map { linkedZ5mFetchTail($0) })
            case "events":
                trace.append(log.take())
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
