#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class Z5nFetchEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let condition = NSCondition()
    private var requests: [String: [NetworkEngineRequest]] = [:]
    private var cancelled: [String: Set<Int>] = [:]

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        condition.lock()
        let index = requests[method]?.count ?? 0
        requests[method, default: []].append(request)
        condition.broadcast()
        condition.unlock()
        return ActionDisposable { [weak self] in
            guard let self else { return }
            self.condition.lock()
            self.cancelled[method, default: []].insert(index)
            self.condition.broadcast()
            self.condition.unlock()
        }
    }

    func payloads(_ method: String) -> [[UInt8]] {
        condition.lock()
        defer { condition.unlock() }
        return (requests[method] ?? []).map { Array($0.payload) }
    }

    func cancelledFlags(_ method: String) -> [Bool] {
        condition.lock()
        defer { condition.unlock() }
        return (0 ..< (requests[method]?.count ?? 0)).map { cancelled[method]?.contains($0) == true }
    }

    func waitCancelled(_ method: String, _ index: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while cancelled[method]?.contains(index) != true {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func flood(_ method: String, _ index: Int, seconds: Int, text: String) -> Bool? {
        guard let request = request(method, index) else { return nil }
        return request.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: seconds, floodWaitErrorText: text, internalServerErrorCount: 0))
    }

    private func request(_ method: String, _ index: Int) -> NetworkEngineRequest? {
        guard wait(method, count: index + 1) else { return nil }
        condition.lock()
        defer { condition.unlock() }
        return requests[method]![index]
    }

    func count(_ method: String) -> Int {
        condition.lock()
        defer { condition.unlock() }
        return requests[method]?.count ?? 0
    }

    func wait(_ method: String, count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while (requests[method]?.count ?? 0) < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func succeed(_ method: String, _ index: Int, _ data: Data) -> Bool {
        guard let request = request(method, index) else { return false }
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        guard let parsed = request.parse(data) else {
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "FIXTURE_PARSE_ERROR"), info: info)))
            return false
        }
        request.completed(.success(.init(result: parsed, info: info)))
        return true
    }

    func fail(_ method: String, _ index: Int, code: Int, text: String) -> Bool {
        guard let request = request(method, index) else { return false }
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        request.completed(.failure(.init(error: MTRpcError(errorCode: Int32(code), errorDescription: text), info: info)))
        return true
    }
}

private final class Z5nFetchLog {
    private let condition = NSCondition()
    private var values: [Any] = []
    private var total = 0

    func add(_ value: Any) {
        condition.lock()
        values.append(value)
        total += 1
        condition.broadcast()
        condition.unlock()
    }

    func take() -> [Any] {
        condition.lock()
        defer { condition.unlock() }
        let result = values
        values = []
        return result
    }

    func wait(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while total < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }
}

private func z5nFetchBytes(_ value: Any) -> Data {
    var data = Data()
    for item in value as! [Any] {
        if let run = item as? [Int] {
            data.append(Data(repeating: UInt8(run[0]), count: run[1]))
        } else {
            data.append(UInt8(item as! Int))
        }
    }
    return data
}

private func z5nFetchIntervals(_ value: Any) -> [(Range<Int64>, MediaBoxFetchPriority)] {
    return (value as! [[Any]]).map { item in
        let lower = (item[0] as! NSNumber).int64Value
        let upper = (item[1] as? NSNumber)?.int64Value ?? Int64.max
        return (lower ..< upper, MediaBoxFetchPriority(rawValue: Int32(item[2] as! Int))!)
    }
}

private func z5nCdnEncrypt(plaintext: Data, key: Data, iv: Data, offset: Int64) -> Data {
    var partIv = iv
    let partIvCount = partIv.count
    partIv.withUnsafeMutableBytes { rawBytes -> Void in
        let bytes = rawBytes.baseAddress!.assumingMemoryBound(to: UInt8.self)
        var ivOffset: Int32 = Int32(clamping: (offset / 16)).bigEndian
        memcpy(bytes.advanced(by: partIvCount - 4), &ivOffset, 4)
    }
    return MTAesCtrDecrypt(plaintext, key, partIv)!
}

private func z5nWriteTlBytes(_ out: inout Data, _ bytes: Data) {
    let n = bytes.count
    if n < 254 {
        out.append(UInt8(n))
        out.append(bytes)
        let pad = (4 - ((1 + n) % 4)) % 4
        if pad > 0 { out.append(Data(count: pad)) }
    } else {
        out.append(254)
        out.append(UInt8(n & 0xff))
        out.append(UInt8((n >> 8) & 0xff))
        out.append(UInt8((n >> 16) & 0xff))
        out.append(bytes)
        let pad = (4 - (n % 4)) % 4
        if pad > 0 { out.append(Data(count: pad)) }
    }
}

private func z5nWriteU32(_ out: inout Data, _ v: UInt32) {
    var le = v.littleEndian
    withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
}

private func z5nWriteI64(_ out: inout Data, _ v: Int64) {
    var le = v.littleEndian
    withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
}

private func z5nCdnFileReply(plaintextByte: UInt8, length: Int, key: Data, iv: Data, offset: Int64) -> Data {
    let plain = Data(repeating: plaintextByte, count: length)
    let cipher = z5nCdnEncrypt(plaintext: plain, key: key, iv: iv, offset: offset)
    var out = Data()
    z5nWriteU32(&out, 0xa99fca4f)
    z5nWriteTlBytes(&out, cipher)
    return out
}

private func z5nCdnHashesReply(chunks: [(Int64, UInt8, Int)]) -> Data {
    var out = Data()
    z5nWriteU32(&out, 0x1cb5c415)
    z5nWriteU32(&out, UInt32(chunks.count))
    for (offset, byte, length) in chunks {
        let plain = Data(repeating: byte, count: length)
        let digest = MTSha256(plain)
        z5nWriteU32(&out, 0xf39b035c)
        z5nWriteI64(&out, offset)
        z5nWriteU32(&out, UInt32(length))
        z5nWriteTlBytes(&out, digest)
    }
    return out
}

func observeLinkedZ5nFetch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = Z5nFetchEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = Z5nFetchLog()
        let intervals = Promise<[(Range<Int64>, MediaBoxFetchPriority)]>()
        let revalidation = MediaReferenceRevalidationContext()
        var fetch: Disposable?
        let disposeOnData = Atomic<Bool>(value: false)
        let extendOnData = Atomic<[(Range<Int64>, MediaBoxFetchPriority)]?>(value: nil)
        let speedLog = Z5nFetchLog()
        network.updateNetworkSpeedLimitedEventNotifyInterval(value: 0)
        let speedDisposable = network.networkSpeedLimitedEvents.start(next: { event in
            if case let .download(.message(id)) = event {
                speedLog.add(["download", id.id] as [Any])
            } else {
                speedLog.add(["other"])
            }
        })
        defer {
            fetch?.dispose()
            speedDisposable.dispose()
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "startV2", "startLegacy":
                let spec = a[1] as! [String: Any]
                let size = (spec["size"] as? NSNumber)?.int64Value
                let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 77, accessHash: 88, size: size, fileReference: nil, fileName: nil)
                let location = (spec["messageId"] as? NSNumber).map { value -> MediaResourceStorageLocation in
                    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(500))
                    return MediaResourceStorageLocation(peerId: peerId, messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value.int32Value))
                }
                let parameters = MediaResourceFetchParameters(tag: nil, info: TelegramCloudMediaResourceFetchInfo(reference: .standalone(resource: resource), preferBackgroundReferenceRevalidation: false, continueInBackground: false), location: location, contentType: 0, isRandomAccessAllowed: true)
                intervals.set(.single(z5nFetchIntervals(spec["intervals"]!)))
                let signal: Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>
                if a[0] as! String == "startV2" {
                    signal = multipartFetchV2(accountPeerId: account.peerId, postbox: account.postbox, network: network, mediaReferenceRevalidationContext: revalidation, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters, encryptionKey: nil, decryptedSize: nil, continueInBackground: false, useMainConnection: false)
                } else {
                    signal = multipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: network, mediaReferenceRevalidationContext: revalidation, networkStatsContext: nil, resource: resource, datacenterId: 2, size: size, intervals: intervals.get(), parameters: parameters)
                }
                fetch = signal.start(next: { result in
                    switch result {
                    case let .resourceSizeUpdated(value):
                        log.add(["size", value] as [Any])
                    case let .dataPart(offset, data, _, _):
                        let head = data.first.map { Int($0) } ?? -1
                        log.add(["data", offset, data.count, head] as [Any])
                        if disposeOnData.swap(false) {
                            fetch?.dispose()
                        }
                        if let value = extendOnData.swap(nil) {
                            intervals.set(.single(value))
                        }
                    default:
                        log.add(["other"])
                    }
                }, error: { _ in
                    log.add(["error"])
                }, completed: {
                    log.add(["completed"])
                })
            case "dispose":
                fetch?.dispose()
            case "extendOnData":
                _ = extendOnData.swap(z5nFetchIntervals(a[1]))
            case "disposeOnData":
                _ = disposeOnData.swap(true)
            case "flood":
                if let result = engine.flood(a[1] as! String, a[2] as! Int, seconds: a[3] as! Int, text: a[4] as! String) {
                    trace.append(result)
                } else {
                    trace.append("no request \(a[1]) \(a[2])")
                }
            case "awaitSpeed":
                if !speedLog.wait(a[1] as! Int) {
                    trace.append("timeout waiting for speed events \(a[1])")
                }
            case "speed":
                trace.append(speedLog.take())
            case "awaitCancelled":
                if !engine.waitCancelled(a[1] as! String, a[2] as! Int) {
                    trace.append("timeout waiting for cancel \(a[1]) \(a[2])")
                }
            case "cancelled":
                trace.append(engine.cancelledFlags(a[1] as! String))
            case "payloads":
                trace.append(engine.payloads(a[1] as! String))
            case "intervals":
                intervals.set(.single(z5nFetchIntervals(a[1])))
            case "await":
                if !engine.wait(a[1] as! String, count: a[2] as! Int) {
                    trace.append("timeout waiting for \(a[1]) \(a[2])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "reply":
                let data = z5nFetchBytes(a[3])
                for index in a[2] as! [Int] {
                    if !engine.succeed(a[1] as! String, index, data) {
                        trace.append("no usable request \(a[1]) \(index)")
                    }
                }
            case "replyCdnPart":
                let index = a[1] as! Int
                let byte = UInt8(a[2] as! Int)
                let length = a[3] as! Int
                let key = Data((a[4] as! [Int]).map { UInt8($0) })
                let iv = Data((a[5] as! [Int]).map { UInt8($0) })
                let offset = (a[6] as! NSNumber).int64Value
                let data = z5nCdnFileReply(plaintextByte: byte, length: length, key: key, iv: iv, offset: offset)
                if !engine.succeed("upload.getCdnFile", index, data) {
                    trace.append("no usable cdn request \(index)")
                }
            case "replyCdnHashes":
                let index = a[1] as! Int
                let chunks = (a[2] as! [[Any]]).map { item in
                    ((item[0] as! NSNumber).int64Value, UInt8(item[1] as! Int), item[2] as! Int)
                }
                let data = z5nCdnHashesReply(chunks: chunks)
                if !engine.succeed("upload.getCdnFileHashes", index, data) {
                    trace.append("no usable hash request \(index)")
                }
            case "fail":
                if !engine.fail(a[1] as! String, a[2] as! Int, code: a[3] as! Int, text: a[4] as! String) {
                    trace.append("no request \(a[1]) \(a[2])")
                }
            case "sleep":
                Thread.sleep(forTimeInterval: Double(a[1] as! Int) / 1000.0)
            case "count":
                trace.append(engine.count(a[1] as! String))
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
