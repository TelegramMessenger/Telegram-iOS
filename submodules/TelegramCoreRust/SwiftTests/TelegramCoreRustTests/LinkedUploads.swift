#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedUploadFields = [String: Any]
private typealias LinkedUploadIntervals = [(Range<Int64>, MediaBoxFetchPriority)]

private func linkedUploadValue<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedUploadResource(_ fields: LinkedUploadFields) throws -> TelegramMediaResource {
    let kind: String = try linkedUploadValue(fields["kind"])
    let size = fields["size"] as? Int64
    let reference = (fields["fileReference"] as? [UInt8]).map { Data($0) }
    switch kind {
    case "document":
        return try CloudDocumentMediaResource(datacenterId: linkedUploadValue(fields["dc"]),
            fileId: linkedUploadValue(fields["id"]), accessHash: linkedUploadValue(fields["hash"]),
            size: size, fileReference: reference, fileName: fields["name"] as? String)
    case "photo":
        return try CloudPhotoSizeMediaResource(datacenterId: linkedUploadValue(fields["dc"]),
            photoId: linkedUploadValue(fields["id"]), accessHash: linkedUploadValue(fields["hash"]),
            sizeSpec: linkedUploadValue(fields["spec"]), size: size, fileReference: reference)
    case "avatar":
        let spec: Int32 = try linkedUploadValue(fields["spec"])
        guard let sizeSpec = CloudPeerPhotoSizeSpec(rawValue: spec) else { throw CocoaError(.fileReadCorruptFile) }
        return try CloudPeerPhotoSizeMediaResource(datacenterId: linkedUploadValue(fields["dc"]),
            photoId: fields["id"] as? Int64, sizeSpec: sizeSpec, volumeId: fields["volume"] as? Int64,
            localId: fields["local"] as? Int32)
    case "sticker":
        return try CloudStickerPackThumbnailMediaResource(datacenterId: linkedUploadValue(fields["dc"]),
            thumbVersion: fields["version"] as? Int32, volumeId: fields["volume"] as? Int64,
            localId: fields["local"] as? Int32)
    case "web":
        return try WebFileReferenceMediaResource(url: linkedUploadValue(fields["url"]),
            size: linkedUploadValue(fields["size"]), accessHash: linkedUploadValue(fields["hash"]))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedUploadUser(_ input: LinkedUploadFields) throws -> PeerReference {
    try .user(id: linkedUploadValue(input["id"]), accessHash: linkedUploadValue(input["hash"]))
}

private func linkedUploadParameters(_ fields: LinkedUploadFields, resource: TelegramMediaResource) throws -> MediaResourceFetchParameters {
    let kind: String = try linkedUploadValue(fields["kind"])
    let reference: MediaResourceReference
    switch kind {
    case "standalone":
        reference = .standalone(resource: resource)
    case "avatar":
        reference = try .avatar(peer: linkedUploadUser(linkedUploadValue(fields["peer"])), resource: resource)
    case "author":
        let peerFields: LinkedUploadFields = try linkedUploadValue(fields["peer"])
        let authorFields: LinkedUploadFields = try linkedUploadValue(fields["author"])
        let peerId = try PeerId(linkedUploadValue(peerFields["id"]) as Int64)
        let messageId = try MessageId(peerId: peerId, namespace: linkedUploadValue(fields["namespace"]), id: linkedUploadValue(fields["message"]))
        let message = try MessageReference(content: .message(peer: linkedUploadUser(peerFields),
            author: linkedUploadUser(authorFields), id: messageId, timestamp: linkedUploadValue(fields["timestamp"]),
            incoming: linkedUploadValue(fields["incoming"]), secret: linkedUploadValue(fields["secret"]),
            threadId: fields["thread"] as? Int64))
        reference = .messageAuthorAvatar(message: message, resource: resource)
    case "sticker":
        reference = try .stickerPackThumbnail(stickerPack: .id(id: linkedUploadValue(fields["id"]),
            accessHash: linkedUploadValue(fields["hash"])), resource: resource)
    case "story":
        let fileId = try MediaId(namespace: linkedUploadValue(fields["namespace"]), id: linkedUploadValue(fields["fileId"]))
        let file = try TelegramMediaFile(fileId: fileId, partialReference: nil, resource: resource,
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: linkedUploadValue(fields["mime"]), size: fields["size"] as? Int64,
            attributes: [], alternativeRepresentations: [])
        reference = try .media(media: .story(peer: linkedUploadUser(linkedUploadValue(fields["peer"])),
            id: linkedUploadValue(fields["story"]), media: file), resource: resource)
    default:
        throw CocoaError(.featureUnsupported)
    }
    return try MediaResourceFetchParameters(tag: nil, info: resourceFetchInfo(reference: reference), location: nil,
        contentType: linkedUploadValue(fields["contentType"]) as UInt8, isRandomAccessAllowed: linkedUploadValue(fields["randomAccess"]))
}

private func linkedUploadIntervals(_ fields: LinkedUploadFields) throws -> LinkedUploadIntervals {
    let ranges: [[Int64]] = try linkedUploadValue(fields["ranges"])
    return try ranges.map { range in
        guard range.count == 3, range[0] <= range[1], let raw = Int32(exactly: range[2]),
            let priority = MediaBoxFetchPriority(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
        return (range[0] ..< range[1], priority)
    }
}

private func linkedUploadSignal(_ fields: LinkedUploadFields, account: Account, intervals: Signal<LinkedUploadIntervals, NoError>) throws -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> {
    let resource = try linkedUploadResource(linkedUploadValue(fields["resource"]))
    let parameters = try (fields["reference"] as? LinkedUploadFields).map { try linkedUploadParameters($0, resource: resource) }
    return try standaloneMultipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
        resource: resource, datacenterId: linkedUploadValue(fields["dc"]), size: fields["size"] as? Int64,
        intervals: intervals, parameters: parameters)
}

private func linkedUploadEvent(_ value: MediaResourceDataFetchResult) -> [Any] {
    switch value {
    case let .dataPart(offset, data, range, complete):
        return ["part", offset, Array(data), range.lowerBound, range.upperBound, complete]
    case let .resourceSizeUpdated(size): return ["size", size]
    case let .progressUpdated(progress): return ["progress", progress]
    case let .replaceHeader(data, range): return ["header", Array(data), range.lowerBound, range.upperBound]
    case let .moveLocalFile(path): return ["localFile", path]
    case .moveTempFile: return ["tempFile"]
    case .copyLocalItem: return ["copyLocalItem"]
    case .reset: return ["reset"]
    }
}

private struct LinkedUploadProgress {
    let events: [[Any]]
    let completed: Bool?

    var observation: LinkedUploadFields {
        ["events": events, "completed": completed.map { $0 as Any } ?? NSNull()]
    }
}

private struct LinkedUploadRun {
    let intervals: Promise<LinkedUploadIntervals>
    let progress: Promise<LinkedUploadProgress>
    let subscription: Disposable

    init(_ fields: LinkedUploadFields, account: Account) throws {
        let intervals = Promise(try linkedUploadIntervals(fields))
        let progress = Promise(LinkedUploadProgress(events: [], completed: nil))
        let events = Atomic<[[Any]]>(value: [])
        let signal = try linkedUploadSignal(fields, account: account, intervals: intervals.get())
        self.intervals = intervals
        self.progress = progress
        self.subscription = signal.start(next: { value in
            let recorded = events.modify { $0 + [linkedUploadEvent(value)] }
            progress.set(.single(LinkedUploadProgress(events: recorded, completed: nil)))
        }, error: { _ in
            progress.set(.single(LinkedUploadProgress(events: events.with { $0 }, completed: false)))
        }, completed: {
            progress.set(.single(LinkedUploadProgress(events: events.with { $0 }, completed: true)))
        })
    }
}

private func linkedUploadReply(_ value: Any?) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    let bytes: [UInt8] = try linkedUploadValue(value)
    return .value(Data(bytes))
}

private func linkedUploadPayloads(_ engine: ScriptedEngine, _ methods: [String]) -> [String: [[UInt8]]] {
    Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
}

func observeLinkedUploads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedUploadFields = [:]
    try host.withAccount { account, engine in
        let replies: [String: [Any]] = try linkedUploadValue(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { try linkedUploadReply($0) })
        }
        let routes: [String: LinkedUploadFields] = try linkedUploadValue(input["routes"])
        for (method, script) in routes {
            let entries: [LinkedUploadFields] = try linkedUploadValue(script["entries"])
            let matches = try Dictionary(uniqueKeysWithValues: entries.map { entry in
                let request: [UInt8] = try linkedUploadValue(entry["request"])
                return (Data(request), try linkedUploadReply(entry["reply"]))
            })
            let fallback = try linkedUploadReply(script["fallback"])
            engine.route(method) { matches[$0] ?? fallback }
        }
        let methods: [String] = try linkedUploadValue(input["methods"])
        let actions: [LinkedUploadFields] = try linkedUploadValue(input["actions"])
        var trace: [Any] = []
        var pending: LinkedUploadRun?
        defer { pending?.subscription.dispose() }
        for action in actions {
            let op: String = try linkedUploadValue(action["op"])
            switch op {
            case "fetch":
                let signal = try linkedUploadSignal(action, account: account, intervals: .single(linkedUploadIntervals(action)))
                let events = Atomic<[[Any]]>(value: [])
                let completed = try host.terminal(signal |> afterNext { value in
                    events.modify { $0 + [linkedUploadEvent(value)] }
                })
                trace.append(LinkedUploadProgress(events: events.with { $0 }, completed: completed).observation)
            case "start":
                pending?.subscription.dispose()
                pending = try LinkedUploadRun(action, account: account)
                trace.append(NSNull())
            case "update":
                let run: LinkedUploadRun = try linkedUploadValue(pending)
                run.intervals.set(try .single(linkedUploadIntervals(action)))
                trace.append(NSNull())
            case "wait":
                let run: LinkedUploadRun = try linkedUploadValue(pending)
                let count: Int = try linkedUploadValue(action["count"])
                let terminal: Bool = try linkedUploadValue(action["terminal"])
                let observed = try host.first(run.progress.get() |> filter { progress in
                    progress.completed != nil || (!terminal && progress.events.count >= count)
                })
                trace.append(observed.observation)
            case "payloads":
                trace.append(linkedUploadPayloads(engine, try linkedUploadValue(action["methods"])))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result = ["trace": trace, "payloads": linkedUploadPayloads(engine, methods)]
    }
    return result
}
#endif
