#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ImportFields = [String: Any]

private func importEvents<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, row: @escaping (T) -> Any) throws -> [Any] {
    let values = Atomic<[Any]>(value: [])
    let failure = Atomic<String?>(value: nil)
    let done = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [row(value)] }
    } |> mapError { error -> E in
        _ = failure.swap(String(describing: error))
        return error
    })
    return [done, values.with { $0 }, failure.with { $0 } as Any]
}

private func importDimensions(_ row: ImportFields) -> PixelDimensions {
    PixelDimensions(width: row["width"] as! Int32, height: row["height"] as! Int32)
}

private func importMedia(_ row: ImportFields) throws -> Media {
    switch row["kind"] as! String {
    case "map":
        return TelegramMediaMap(latitude: row["latitude"] as! Double, longitude: row["longitude"] as! Double,
            heading: nil, accuracyRadius: nil, venue: nil)
    case "image":
        let sizes = (row["sizes"] as! [ImportFields]).map { size in
            TelegramMediaImageRepresentation(dimensions: importDimensions(size), resource: LocalFileMediaResource(fileId: size["resource"] as! Int64),
                progressiveSizes: [], immediateThumbnailData: nil)
        }
        return TelegramMediaImage(imageId: MediaId(namespace: row["namespace"] as! Int32, id: row["id"] as! Int64),
            representations: sizes, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "file":
        return TelegramMediaFile(fileId: MediaId(namespace: row["namespace"] as! Int32, id: row["id"] as! Int64),
            partialReference: nil, resource: LocalFileMediaResource(fileId: row["resource"] as! Int64), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: row["mime"] as! String, size: row["size"] as? Int64,
            attributes: [.FileName(fileName: row["name"] as! String)], alternativeRepresentations: [])
    default: throw CocoaError(.featureUnsupported)
    }
}

private func importMediaRow(_ media: Media) -> [Any] {
    let flags = [isPreuploadableMedia(media), isPreuploadableMedia(media, allowAlreadyCloud: true)]
    if let image = media as? TelegramMediaImage {
        let reference = image.reference.map { value -> [Any] in
            switch value {
            case let .cloud(id, hash, bytes): return [id, hash, bytes.map { Array($0) } as Any]
            }
        }
        return ["image", image.imageId.namespace, image.imageId.id, reference as Any,
            image.representations.map { [$0.dimensions.width, $0.dimensions.height] }, flags]
    }
    if let file = media as? TelegramMediaFile {
        let resource = file.resource as? CloudDocumentMediaResource
        return ["file", file.fileId.namespace, file.fileId.id, resource?.fileId as Any, resource?.accessHash as Any,
            resource?.fileReference.map { Array($0) } as Any, file.fileName as Any, file.size as Any, file.mimeType, flags]
    }
    return [String(describing: media), flags]
}

private func importStandaloneRow(_ event: StandaloneUploadMediaEvent) -> Any {
    switch event {
    case let .progress(value): return value
    case let .result(.media(.standalone(media))): return importMediaRow(media)
    default: return String(describing: event)
    }
}

func observeLinkedHistoryImport(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: ImportFields = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        for (method, values) in scripts {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        if let route = input["gate"] as? ImportFields {
            let group = DispatchGroup()
            group.enter()
            let suffix = Data(route["suffix"] as! [UInt8])
            let reply = Data(route["reply"] as! [UInt8])
            let delay = route["delay"] as! Int
            let pending = Atomic<Bool>(value: true)
            engine.route(route["method"] as! String) { payload in
                if payload.suffix(suffix.count) == suffix, pending.swap(false) {
                    return .releasing(group, reply)
                }
                return .after(group, delay: .milliseconds(delay), reply)
            }
        }
        let api = TelegramEngine(account: account).historyImport
        var files: [String: TempBoxFile] = [:]
        defer { for file in files.values { TempBox.shared.dispose(file) } }
        let session = Atomic<TelegramEngine.HistoryImport.Session?>(value: nil)
        var trace: [Any] = []
        for action in input["actions"] as! [ImportFields] {
            func peer() -> PeerId { PeerId(action["peer"] as! Int64) }
            func file() -> TempBoxFile { files[action["file"] as! String]! }
            func data() -> Data { Data(action["bytes"] as! [UInt8]) }
            switch action["op"] as! String {
            case "users":
                let users = (action["ids"] as! [Int64]).map(host.fixtureUser)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: users, update: { _, updated in updated })
                })
            case "temp":
                TempBox.initializeShared(basePath: account.basePath, processType: action["process"] as! String,
                    launchSpecificId: action["launch"] as! Int64)
            case "file":
                let name = action["file"] as! String
                let value = TempBox.shared.tempFile(fileName: name)
                files[name] = value
                if let bytes = action["bytes"] as? [UInt8] { try Data(bytes).write(to: URL(fileURLWithPath: value.path)) }
            case "exists":
                trace.append(FileManager.default.fileExists(atPath: file().path))
            case "header":
                trace.append(try importEvents(api.getInfo(header: action["header"] as! String), host: host) { info in
                    switch info {
                    case let .privateChat(title): return ["private", title as Any] as [Any]
                    case let .group(title): return ["group", title as Any] as [Any]
                    case let .unknown(title): return ["unknown", title as Any] as [Any]
                    }
                })
            case "check":
                trace.append(try importEvents(api.checkPeerImport(peerId: peer()), host: host) { value in
                    switch value {
                    case .allowed: return ["allowed"]
                    case let .alert(text): return ["alert", text]
                    }
                })
            case "init":
                let signal = api.initSession(peerId: peer(), file: file(), mediaCount: action["count"] as! Int32)
                trace.append(try importEvents(signal, host: host) { value in
                    _ = session.swap(value)
                    return "session"
                })
            case "start":
                trace.append(try importEvents(api.startImport(session: session.with { $0 }!), host: host) { String(describing: $0) })
            case "attach":
                let kind: TelegramEngine.HistoryImport.MediaType
                switch action["kind"] as! String {
                case "photo": kind = .photo
                case "file": kind = .file
                case "video": kind = .video
                case "sticker": kind = .sticker
                case "voice": kind = .voice
                default: throw CocoaError(.featureUnsupported)
                }
                let signal = api.uploadMedia(session: session.with { $0 }!, file: file(), disposeFileAfterDone: action["dispose"] as! Bool,
                    fileName: action["name"] as! String, mimeType: action["mime"] as! String, type: kind)
                trace.append(try importEvents(signal, host: host) { $0 })
            case "image":
                let signal = standaloneUploadedImage(postbox: account.postbox, network: account.network, peerId: peer(),
                    text: action["text"] as! String, source: .data(data()), dimensions: importDimensions(action))
                trace.append(try importEvents(signal, host: host, row: importStandaloneRow))
            case "document":
                let signal = standaloneUploadedFile(postbox: account.postbox, network: account.network, peerId: peer(),
                    text: action["text"] as! String, source: .data(data()), thumbnailData: (action["thumb"] as? [UInt8]).map { Data($0) },
                    mimeType: action["mime"] as! String, attributes: [.FileName(fileName: action["name"] as! String)],
                    hintFileIsLarge: action["large"] as! Bool)
                trace.append(try importEvents(signal, host: host, row: importStandaloneRow))
            case "store":
                let resource = LocalFileMediaResource(fileId: action["resource"] as! Int64)
                account.postbox.mediaBox.storeResourceData(resource.id, data: data(), synchronous: true)
            case "cloud":
                let medium = try importMedia(action["media"] as! ImportFields)
                let signal = uploadMediaToCloud(network: account.network, postbox: account.postbox,
                    messageMediaPreuploadManager: account.messageMediaPreuploadManager, peerId: peer(), media: medium)
                let events = try importEvents(signal, host: host) { event in
                    switch event {
                    case let .progress(value): return value
                    case let .done(value): return importMediaRow(value)
                    }
                }
                trace.append([isPreuploadableMedia(medium), events] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
