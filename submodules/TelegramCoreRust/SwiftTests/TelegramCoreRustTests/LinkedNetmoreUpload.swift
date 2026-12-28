#if RUST_REFERENCE
import Foundation
import CryptoUtils
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private struct LinkedNetmorePartRequest {
    let constructor: UInt32
    let fileId: Int64
    let part: Int32
    let total: Int32?
    let bytes: Data

    init(_ payload: Data) {
        let data = [UInt8](payload)
        var offset = 0
        func read(_ count: Int) -> UInt64 {
            var value: UInt64 = 0
            for i in 0 ..< count {
                value |= UInt64(data[offset + i]) << (8 * i)
            }
            offset += count
            return value
        }
        constructor = UInt32(read(4))
        fileId = Int64(bitPattern: read(8))
        part = Int32(bitPattern: UInt32(read(4)))
        total = constructor == 0xde7b673d ? Int32(bitPattern: UInt32(read(4))) : nil
        var length = Int(read(1))
        if length == 254 {
            length = Int(read(3))
        }
        bytes = payload.subdata(in: offset ..< offset + length)
    }
}

func observeLinkedNetmoreUpload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, accountEngine in
        let engine = LinkedNetmoreEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let log = LinkedNetmoreLog()
        let speed = network.networkSpeedLimitedEvents.start(next: { event in
            switch event {
            case .upload: log.add(["speed", "upload"])
            case .download: log.add(["speed", "download"])
            }
        })
        let ended = DispatchSemaphore(value: 0)
        let subscribed = DispatchSemaphore(value: 0)
        let path = account.basePath + "/linked-netmore-upload"
        let custom = ValuePipe<MediaResourceData>()
        var upload: Disposable?
        defer {
            upload?.dispose()
            speed.dispose()
        }
        var content = Data()
        var secret: (parts: Bool, key: SecretFileEncryptionKey, size: Int64)?
        func requests(_ method: String) -> [LinkedNetmorePartRequest] {
            return engine.payloads(method).map { LinkedNetmorePartRequest($0) }
        }
        func isUploadId(_ id: Int64) -> Bool {
            let first = requests("upload.saveFilePart").first ?? requests("upload.saveBigFilePart").first
            return first.map { $0.fileId == id } ?? true
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "start":
                let spec = a[1] as! [String: Any]
                let size = spec["size"] as? Int ?? 0
                content = linkedNetmorePattern(size: size, block: spec["block"] as? Int ?? 16384)
                let source: MultipartUploadSource
                switch spec["source"] as! String {
                case "data": source = .data(content)
                case "custom":
                    source = .custom(Signal { subscriber in
                        let disposable = custom.signal().start(next: { subscriber.putNext($0) })
                        subscribed.signal()
                        return disposable
                    })
                case "temp":
                    TempBox.initializeShared(basePath: account.basePath, processType: "linked-netmore", launchSpecificId: 1)
                    let file = TempBox.shared.tempFile(fileName: "linked-netmore")
                    try content.write(to: URL(fileURLWithPath: file.path))
                    source = .tempFile(file)
                case "missingTemp":
                    TempBox.initializeShared(basePath: account.basePath, processType: "linked-netmore", launchSpecificId: 1)
                    source = .tempFile(TempBox.shared.tempFile(fileName: "linked-netmore-missing"))
                case "web":
                    setupAccount(account)
                    source = .resource(.standalone(resource: WebFileReferenceMediaResource(url: "https://fixture.invalid/a", size: 100, accessHash: 5)))
                default: throw CocoaError(.featureUnsupported)
                }
                upload = multipartUpload(network: network, postbox: account.postbox, source: source, encrypt: spec["encrypt"] as? Bool ?? false, tag: nil, hintFileSize: (spec["hint"] as? NSNumber)?.int64Value, hintFileIsLarge: spec["large"] as? Bool ?? false, forceNoBigParts: spec["forceNoBig"] as? Bool ?? false, useLargerParts: spec["larger"] as? Bool ?? false, increaseParallelParts: spec["parallel"] as? Bool ?? false, useMultiplexedRequests: spec["multiplexed"] as? Bool ?? true).start(next: { result in
                    switch result {
                    case let .progress(value):
                        log.add(["progress", Int((Double(value) * 1000000.0).rounded())])
                    case let .inputFile(file):
                        switch file {
                        case let .inputFile(data):
                            log.add(["inputFile", isUploadId(data.id), Int(data.parts), data.name, data.md5Checksum] as [Any])
                        case let .inputFileBig(data):
                            log.add(["inputFileBig", isUploadId(data.id), Int(data.parts), data.name] as [Any])
                        default:
                            log.add(["otherFile"])
                        }
                    case let .inputSecretFile(file, size, key):
                        switch file {
                        case let .inputEncryptedFileUploaded(data):
                            secret = (false, key, size)
                            log.add(["secret", isUploadId(data.id), Int(data.parts), size, data.md5Checksum, Int(data.keyFingerprint)] as [Any])
                        case let .inputEncryptedFileBigUploaded(data):
                            secret = (true, key, size)
                            log.add(["secretBig", isUploadId(data.id), Int(data.parts), size, Int(data.keyFingerprint)] as [Any])
                        default:
                            log.add(["otherSecret"])
                        }
                    }
                }, error: { _ in
                    log.add(["error"])
                    ended.signal()
                }, completed: {
                    log.add(["completed"])
                    ended.signal()
                })
                if spec["source"] as! String == "custom", subscribed.wait(timeout: .now() + 20) == .timedOut {
                    trace.append("timeout waiting for the file subscription")
                }
            case "data":
                let size = a[1] as! Int
                let stored = a[2] as! Int
                content = linkedNetmorePattern(size: stored, block: a[4] as! Int)
                try content.write(to: URL(fileURLWithPath: path))
                custom.putNext(MediaResourceData(path: path, offset: 0, size: Int64(size), complete: a[3] as! Bool))
            case "auto":
                engine.automaticReply(a[1] as! String, Data((a[2] as! [Int]).map { UInt8($0) }))
            case "await":
                if !engine.wait(a[1] as! String, count: a[2] as! Int) {
                    trace.append("timeout waiting for \(a[1]) \(a[2])")
                }
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "ok":
                for index in a[2] as! [Int] {
                    if !engine.succeed(a[1] as! String, index, Data((a[3] as! [Int]).map { UInt8($0) })) {
                        trace.append("no usable request \(a[1]) \(index)")
                    }
                }
            case "fail":
                if !engine.fail(a[1] as! String, a[2] as! Int, code: a[3] as! Int, text: a[4] as! String) {
                    trace.append("no request \(a[1]) \(a[2])")
                }
            case "flood":
                trace.append(engine.floodWait(a[1] as! String, a[2] as! Int, seconds: a[3] as! Int, text: a[4] as! String))
            case "awaitEnd":
                if ended.wait(timeout: .now() + 20) == .timedOut {
                    trace.append("timeout waiting for the end")
                }
            case "accountRoute":
                let text = a[2] as! String
                accountEngine.route(a[1] as! String) { _ in .error(text) }
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
            case "count":
                trace.append(engine.count(a[1] as! String))
            case "events":
                trace.append(log.take())
            case "parts":
                let parts = requests(a[1] as! String).sorted(by: { $0.part < $1.part })
                trace.append(parts.map { value -> [Any] in
                    let runs: Any = (a[2] as! Bool) ? linkedNetmoreRuns(value.bytes) as Any : value.bytes.count as Any
                    return [Int(value.constructor), isUploadId(value.fileId), Int(value.part), value.total.map { Int($0) as Any } ?? NSNull(), runs]
                })
            case "secret":
                let method = a[1] as! String
                var ordered: [Int32: Data] = [:]
                for value in requests(method) {
                    ordered[value.part] = value.bytes
                }
                var joined = Data()
                for part in ordered.keys.sorted() {
                    joined.append(ordered[part]!)
                }
                let value = secret!
                var iv = value.key.aesIv
                let length = joined.count
                joined.withUnsafeMutableBytes { bytes in
                    iv.withUnsafeMutableBytes { ivBytes in
                        MTAesDecryptBytesInplaceAndModifyIv(bytes.baseAddress!, length, value.key.aesKey, ivBytes.baseAddress!)
                    }
                }
                trace.append([
                    "key": Array(value.key.aesKey).map { Int($0) },
                    "iv": Array(value.key.aesIv).map { Int($0) },
                    "length": length,
                    "plain": linkedNetmoreRuns(joined.prefix(Int(value.size)))
                ] as [String: Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
