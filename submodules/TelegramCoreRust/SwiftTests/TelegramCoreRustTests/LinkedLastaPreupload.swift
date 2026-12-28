#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias HoldFields = [String: Any]

private func holdField<T>(_ input: HoldFields, _ key: String) throws -> T {
    guard let value = input[key] as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func holdWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(25)
    while !ready() {
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    return true
}

private func holdState(_ state: EngineMediaPreuploadState?) -> String {
    switch state {
    case nil: return "nil"
    case .progress: return "progress"
    case let .done(media): return "done \(media.id?.namespace ?? -1) \(media.id?.id ?? -1)"
    case .failed: return "failed"
    }
}

func observeLinkedLastaPreupload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [HoldFields] = try holdField(input, "steps")
    let replies: [String: [Any]] = try holdField(input, "replies")
    let methods: [String] = try holdField(input, "methods")
    var result: HoldFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                guard let bytes = value as? [UInt8] else { throw CocoaError(.fileReadCorruptFile) }
                return .value(Data(bytes))
            })
        }
        let messages = TelegramEngine(account: account).messages
        var files: [String: EngineMedia] = [:]
        var needs: [String: MediaPreuploadNeeds] = [:]
        var watches: [Disposable] = []
        defer { watches.forEach { $0.dispose() } }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try holdField(step, "op")
            switch operation {
            case "peer":
                let user = host.fixtureUser(try holdField(step, "id"))
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
                    return true
                })
            case "file":
                let fileId: Int64 = try holdField(step, "id")
                let size: Int = try holdField(step, "size")
                let resource = LocalFileMediaResource(fileId: fileId)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data((0 ..< size).map { UInt8($0 % 251) }), synchronous: true)
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil,
                    resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                    mimeType: "application/octet-stream", size: Int64(size), attributes: [.FileName(fileName: "doc.bin")], alternativeRepresentations: [])
                files[try holdField(step, "name")] = EngineMedia(file)
            case "place":
                files[try holdField(step, "name")] = EngineMedia(TelegramMediaMap(latitude: 1, longitude: 2, heading: nil,
                    accuracyRadius: nil, venue: nil))
            case "needs":
                needs[try holdField(step, "name")] = messages.makeMediaPreuploadNeeds()
            case "update":
                let names: [String] = try holdField(step, "media")
                let holder = needs[try holdField(step, "name") as String]
                holder?.update(peerId: PeerId(try holdField(step, "peer") as Int64), media: names.compactMap { files[$0] })
            case "release":
                needs.removeValue(forKey: try holdField(step, "name"))
            case "state":
                let id = MediaId(namespace: Namespaces.Media.LocalFile, id: try holdField(step, "id"))
                let seen = Atomic<[String]>(value: [])
                watches.append(messages.mediaPreuploadState(id: id).start(next: { state in
                    let text = holdState(state)
                    _ = seen.modify { $0.last == text ? $0 : $0 + [text] }
                }))
                let until: String = try holdField(step, "until")
                _ = holdWait { seen.with { $0.last == until } }
                return seen.with { $0.last ?? "none" }
            case "idle":
                RunLoop.current.run(until: Date().addingTimeInterval(try holdField(step, "seconds")))
                return engine.payloads(try holdField(step, "method")).count
            default:
                throw CocoaError(.featureUnsupported)
            }
            return NSNull()
        }
        needs.removeAll()
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif
