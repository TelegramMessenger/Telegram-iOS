#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func filesContext(_ value: Any) -> SecureIdAccessContext {
    SecureIdAccessContext(secret: secureidData(value), id: 7)
}

private func filesResource(_ a: [Any], idOffset: Int64) -> SecureFileMediaResource {
    let numbers = a[1 ... 5].map { ($0 as! NSNumber).int64Value }
    return SecureFileMediaResource(file: SecureIdFileReference(id: numbers[0] + idOffset, accessHash: numbers[1], size: numbers[2], datacenterId: Int32(numbers[3]),
                                                               timestamp: Int32(numbers[4]), fileHash: secureidData(a[6]), encryptedSecret: secureidData(a[7])))
}

func observeLinkedSecureidFiles(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [String]] {
            engine.enqueue(method, replies.map { reply in
                reply.hasPrefix("=") ? .value(secureidData(String(reply.dropFirst()))) : .error(reply)
            })
        }
        let telegramEngine = TelegramEngine(account: account)
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "upload":
                let resource = LocalFileMediaResource(fileId: (a[1] as! NSNumber).int64Value)
                if !(a[2] is NSNull) {
                    account.postbox.mediaBox.storeResourceData(resource.id, data: secureidData(a[2]))
                }
                let signal = uploadSecureIdFile(context: filesContext(a[3]), engine: telegramEngine, resource: EngineMediaResource(resource))
                trace.append(secureidOutcome(signal, (a[4] as! NSNumber).doubleValue) { result -> Any in
                    switch result {
                    case let .progress(value):
                        return ["progress", Double(value)] as [Any]
                    case let .result(file, data):
                        return ["result", file.id, file.parts, file.md5Checksum, secureidHex(data), secureidHex(file.fileHash), secureidHex(file.encryptedSecret)] as [Any]
                    }
                })
            case "uploadSize":
                let resource = LocalFileMediaResource(fileId: (a[1] as! NSNumber).int64Value)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data(count: (a[2] as! NSNumber).intValue))
                let signal = uploadSecureIdFile(context: filesContext(a[3]), engine: telegramEngine, resource: EngineMediaResource(resource))
                let events = secureidOutcome(signal, 60)
                trace.append([events.last!, engine.payloads("upload.saveBigFilePart").count] as [Any])
            case "decrypt":
                let data = decryptedSecureIdFile(context: filesContext(a[4]), encryptedData: secureidData(a[1]), fileHash: secureidData(a[2]), encryptedSecret: secureidData(a[3]))
                trace.append(secureidOptional(data.map(secureidHex)))
            case "resource":
                let resource = filesResource(a, idOffset: 0)
                let encoder = PostboxEncoder()
                resource.encode(encoder)
                let decoded = SecureFileMediaResource(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
                let location = Buffer()
                resource.apiInputLocation(fileReference: nil)!.serialize(location, true)
                trace.append([resource.id.stringRepresentation, resource.datacenterId, resource.size!,
                              resource.isEqual(to: decoded), resource.isEqual(to: filesResource(a, idOffset: 1)), resource.isEqual(to: LocalFileMediaResource(fileId: 1)),
                              secureidHex(location.makeData()),
                              secureidOptional(resource.decrypt(data: secureidData(a[8]), params: "none").map(secureidHex)),
                              secureidOptional(resource.decrypt(data: secureidData(a[8]), params: filesContext(a[9])).map(secureidHex))] as [Any])
            default:
                preconditionFailure()
            }
        }
        requests = engine.payloads("upload.saveFilePart").map { [UInt8]($0) }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
