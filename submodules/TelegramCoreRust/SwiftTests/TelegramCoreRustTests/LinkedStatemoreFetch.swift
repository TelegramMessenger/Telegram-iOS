#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private final class OtherResource: TelegramMediaResource {
    var id: MediaResourceId { MediaResourceId("other") }
    var size: Int64? { nil }
    init() {}
    required init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(to: MediaResource) -> Bool { false }
}

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func resource(_ fields: Fields, directory: URL) throws -> MediaResource {
    switch fields["type"] as! String {
    case "empty":
        return EmptyMediaResource()
    case "secret":
        return SecretFileMediaResource(fileId: int(fields["id"]), accessHash: int(fields["hash"]), containerSize: 16, decryptedSize: 16, datacenterId: 2,
            key: SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: 32), aesIv: Data(repeating: 2, count: 32)))
    case "cloud":
        return CloudDocumentMediaResource(datacenterId: 2, fileId: int(fields["id"]), accessHash: int(fields["hash"]), size: (fields["size"] as? NSNumber)?.int64Value,
            fileReference: Data([3, 7]), fileName: nil)
    case "web":
        return WebFileReferenceMediaResource(url: fields["url"] as! String, size: int(fields["size"]), accessHash: int(fields["hash"]))
    case "local":
        let path = directory.appendingPathComponent("source").path
        try Data((fields["content"] as! String).utf8).write(to: URL(fileURLWithPath: path))
        return LocalFileReferenceMediaResource(localFilePath: path, randomId: 1, isUniquelyReferencedTemporaryFile: fields["unique"] as! Bool)
    case "http":
        return HttpReferenceMediaResource(url: fields["url"] as! String, size: nil)
    case "wallpaper":
        return WallpaperDataResource(slug: fields["slug"] as! String)
    default:
        return OtherResource()
    }
}

private func describe(_ result: MediaResourceDataFetchResult, directory: URL) -> [Any] {
    switch result {
    case .reset:
        return ["reset"]
    case let .dataPart(offset, data, range, complete):
        return ["data", offset, data.count, range.lowerBound, range.upperBound, complete]
    case let .moveLocalFile(path):
        return ["move", URL(fileURLWithPath: path).lastPathComponent]
    case let .copyLocalItem(item):
        let destination = directory.appendingPathComponent("copy")
        let first = item.copyTo(url: destination)
        let second = item.copyTo(url: destination)
        return ["copy", first, second, (try? String(contentsOf: destination, encoding: .utf8)) ?? ""]
    default:
        return [String(describing: result)]
    }
}

func observeLinkedStatemoreFetch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        let directory = URL(fileURLWithPath: account.basePath).appendingPathComponent("fetch-scratch")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for step in input["steps"] as! [Fields] {
            let value = try resource(step["resource"] as! Fields, directory: directory)
            guard let signal = fetchResource(account: account, resource: value, intervals: .single([(0 ..< Int64.max, .default)]), parameters: nil) else {
                trace.append("none")
                continue
            }
            let events = Atomic<[[Any]]>(value: [])
            let disposable = signal.start(next: { result in
                let described = describe(result, directory: directory)
                _ = events.modify { $0 + [described] }
            }, error: { _ in
                _ = events.modify { $0 + [["error"]] }
            }, completed: {
                _ = events.modify { $0 + [["completed"]] }
            })
            let count = Int(int(step["events"]))
            let method = step["method"] as? String
            let deadline = Date(timeIntervalSinceNow: 20)
            while (events.with { $0.count } < count || method.map { engine.payloads($0).isEmpty } ?? false) && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            disposable.dispose()
            trace.append(events.with { $0 })
        }
        for method in input["methods"] as? [String] ?? [] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
