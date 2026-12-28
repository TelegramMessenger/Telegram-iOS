#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class EngineRepresentation: EngineMediaResourceRepresentation {
    let uniqueId: String
    let keepDuration: CachedMediaRepresentationKeepDuration

    init(uniqueId: String, short: Bool) {
        self.uniqueId = uniqueId
        self.keepDuration = short ? .shortLived : .general
    }

    func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
        to.uniqueId == self.uniqueId
    }
}

private func engineStatus(_ status: EngineMediaResource.FetchStatus) -> [Any] {
    switch status {
    case let .Remote(progress): return ["remote", Double(progress)]
    case .Local: return ["local"]
    case let .Fetching(isActive, progress): return ["fetching", isActive, Double(progress)]
    case let .Paused(progress): return ["paused", Double(progress)]
    }
}

private func engineSource(_ name: String) -> MediaResourceStatus {
    switch name {
    case "remote": return .Remote(progress: 0.25)
    case "local": return .Local
    case "fetching": return .Fetching(isActive: true, progress: 0.5)
    default: return .Paused(progress: 0.75)
    }
}

private func engineResource(_ step: [String: Any]) -> EngineMediaResource {
    EngineMediaResource(LocalFileMediaResource(fileId: (step["file"] as! NSNumber).int64Value, size: (step["size"] as? NSNumber)?.int64Value))
}

private func engineText(_ data: Data?) -> Any {
    data.map { String(decoding: $0, as: UTF8.self) as Any } ?? NSNull()
}

private func engineHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func observeLinkedResourcesEngine(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply["error"] as? String {
                    return .error(text)
                }
                return .value(Data((reply["value"] as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        TempBox.initializeShared(basePath: account.basePath, processType: "resources-engine", launchSpecificId: 1)
        let resources = TelegramEngine(account: account).resources
        let box = account.postbox.mediaBox
        let scratch = account.basePath + "/scratch"
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)

        func normalized(_ path: String) -> String {
            for (name, root) in [("media", box.basePath), ("scratch", scratch), ("media", resources.mediaBasePath)] {
                for prefix in [root + "/", URL(fileURLWithPath: root).resolvingSymlinksInPath().path + "/"] {
                    if path.hasPrefix(prefix) {
                        return "\(name):" + path.dropFirst(prefix.count)
                    }
                }
            }
            return path
        }

        func identifier(_ value: Any?) -> EngineMediaResource.Id {
            EngineMediaResource.Id(value as! String)
        }

        func settle() {
            box.dataQueue.sync {}
        }

        func describe(_ data: EngineMediaResource.ResourceData) -> [String: Any] {
            var result: [String: Any] = [
                "path": data.availableSize == 0 && !data.isComplete ? "-" : normalized(data.storagePath),
                "available": data.availableSize,
                "complete": data.isComplete
            ]
            if data.isComplete {
                let mapped = data.mediaResourceData
                let exported = scratch + "/exported"
                try? FileManager.default.removeItem(atPath: exported)
                let didExport = data.export(to: exported)
                let lease = data.lease(fileName: "leased.bin")
                result["mapped"] = [mapped.offset, mapped.size, mapped.complete] as [Any]
                result["read"] = engineText(data.read())
                result["reader"] = data.reader().map { [$0.contentSize, engineText($0.readAll())] as [Any] } ?? NSNull()
                result["lease"] = lease.map { [engineText(try? Data(contentsOf: URL(fileURLWithPath: $0.path))), $0.isDecryptedCopy] as [Any] } ?? NSNull()
                result["export"] = [didExport, engineText(try? Data(contentsOf: URL(fileURLWithPath: exported)))] as [Any]
                withExtendedLifetime(lease) {}
            }
            return result
        }

        func run<T, E>(_ signal: Signal<T, E>, _ map: @escaping (T) -> Any) throws -> [Any] {
            let values = Atomic<[Any]>(value: [])
            let succeeded = try host.terminal(signal |> afterNext { value in
                let mapped = map(value)
                _ = values.modify { $0 + [mapped] }
            })
            return values.with { $0 } + [succeeded ? "completed" : "failed"]
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "store":
                resources.storeResourceData(id: identifier(step["id"]), data: Data((step["data"] as! String).utf8), synchronous: step["synchronous"] as! Bool)
                settle()
            case "partial":
                try Data((step["data"] as! String).utf8).write(to: URL(fileURLWithPath: box.storePathsForId(MediaResourceId(step["id"] as! String)).partial))
            case "temp":
                try Data((step["data"] as! String).utf8).write(to: URL(fileURLWithPath: scratch + "/" + (step["name"] as! String)))
            case "transfer":
                let from = step["from"] as! String
                let to = step["to"] as! String
                switch step["kind"] as! String {
                case "moveOut": resources.moveResourceData(id: EngineMediaResource.Id(from), toTempPath: scratch + "/" + to)
                case "moveIn": resources.moveResourceData(id: EngineMediaResource.Id(to), fromTempPath: scratch + "/" + from)
                case "copyIn": resources.copyResourceData(id: EngineMediaResource.Id(to), fromTempPath: scratch + "/" + from)
                case "move": resources.moveResourceData(from: EngineMediaResource.Id(from), to: EngineMediaResource.Id(to), synchronous: true)
                case "copy": resources.copyResourceData(from: EngineMediaResource.Id(from), to: EngineMediaResource.Id(to), synchronous: true)
                default: throw CocoaError(.featureUnsupported)
                }
                settle()
            case "scratch":
                observations.append((try FileManager.default.contentsOfDirectory(atPath: scratch)).sorted().map {
                    [$0, engineText(try? Data(contentsOf: URL(fileURLWithPath: scratch + "/" + $0)))] as [Any]
                })
            case "data":
                observations.append(describe(try host.first(resources.data(id: identifier(step["id"]), attemptSynchronously: step["sync"] as? Bool ?? false))))
            case "resourceData":
                observations.append(describe(try host.first(resources.data(resource: engineResource(step), pathExtension: step["extension"] as? String, waitUntilFetchStatus: step["wait"] as! Bool, incremental: step["incremental"] as! Bool, attemptSynchronously: step["sync"] as! Bool))))
            case "paths":
                let id = identifier(step["id"])
                let resource = EngineMediaResource(LocalFileMediaResource(fileId: (step["file"] as! NSNumber).int64Value))
                observations.append([
                    normalized(resources.resourceStoragePath(resource: resource)),
                    normalized(resources.resourcePath(resource: resource)),
                    normalized(resources.shortLivedResourceCachePathPrefix(id: id)),
                    resources.completedResourceStoragePath(id: id).map(normalized) as Any,
                    resources.completedResourceStoragePath(id: id, pathExtension: "txt").map(normalized) as Any,
                    resources.completedResourcePath(id: id).map(normalized) as Any
                ] as [Any])
            case "status":
                let signal: Signal<EngineMediaResource.FetchStatus, NoError>
                if let id = step["id"] as? String {
                    signal = resources.status(id: EngineMediaResource.Id(id), resourceSize: (step["size"] as! NSNumber).int64Value)
                } else {
                    signal = resources.status(resource: engineResource(step), approximateSynchronousValue: step["approximate"] as! Bool)
                }
                observations.append(engineStatus(try host.first(signal)))
            case "statusKinds":
                observations.append((step["kinds"] as! [String]).map { name -> [Any] in
                    let status = EngineMediaResource.FetchStatus(engineSource(name))
                    return [engineStatus(status), status._asStatus() == engineSource(name), status == EngineMediaResource.FetchStatus(engineSource("local"))]
                })
            case "range":
                let value = try host.first(resources.rangeData(resource: engineResource(step), size: (step["size"] as! NSNumber).int64Value, range: (step["from"] as! NSNumber).int64Value ..< (step["to"] as! NSNumber).int64Value))
                observations.append([engineText(value.0), value.1] as [Any])
            case "ranges":
                observations.append(try host.first(resources.resourceRangesStatus(resource: engineResource(step))).ranges.map { [$0.lowerBound, $0.upperBound] })
            case "fetch":
                let resource = engineResource(step)
                let reference = MediaResourceReference.standalone(resource: resource._asResource())
                let range: Range<Int64> = 0 ..< 4
                let signal: Signal<FetchResourceSourceType, FetchResourceError>
                switch step["kind"] as! String {
                case "range": signal = resources.fetch(reference: reference, userLocation: .other, userContentType: .file, range: (range, .default))
                case "ranges": signal = resources.fetch(reference: reference, userLocation: .other, userContentType: .file, ranges: [(range, .default)])
                default: signal = resources.fetchedResource(resource: resource)
                }
                observations.append(try run(signal) { value -> Any in
                    switch value {
                    case .local: return "local"
                    case .remote: return "remote"
                    }
                })
            case "custom":
                let content = step["content"] as? String
                let fetch = content.map { text in
                    EngineMediaResource.Fetch {
                        Signal { subscriber in
                            let file = TempBox.shared.tempFile(fileName: "custom")
                            try? Data(text.utf8).write(to: URL(fileURLWithPath: file.path))
                            subscriber.putNext(.moveTempFile(file: file))
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                    }
                }
                let signal = resources.custom(id: step["id"] as! String, fetch: fetch, cacheTimeout: (step["short"] as! Bool) ? .shortLived : .default, attemptSynchronously: step["sync"] as! Bool)
                    |> filter { $0.isComplete || content == nil }
                observations.append(describe(try host.first(signal)))
            case "representation":
                let resource = engineResource(step)
                let representation = EngineRepresentation(uniqueId: step["name"] as! String, short: step["short"] as! Bool)
                let id = EngineMediaResource.Id(resource._asResource().id)
                if let content = step["content"] as? String {
                    resources.storeCachedRepresentation(resource: resource, representation: representation, data: Data(content.utf8))
                    settle()
                }
                observations.append([
                    "paths": [
                        normalized(resources.cachedRepresentationStoragePath(id: id, representation: representation)),
                        normalized(resources.cachedRepresentationCompletePath(id: id, representation: representation)),
                        normalized(resources.cachedRepresentationStoragePath(id: step["name"] as! String, representationId: "scaled", keepDuration: representation.keepDuration)),
                        normalized(resources.cachedRepresentationPath(id: step["name"] as! String, representationId: "scaled", keepDuration: representation.keepDuration))
                    ],
                    "data": describe(try host.first(resources.cachedRepresentation(resource: resource, representation: representation, complete: step["content"] != nil, fetch: false, attemptSynchronously: true)))
                ] as [String: Any])
            case "remove":
                observations.append(try run(resources.removeCachedResources(ids: (step["ids"] as! [String]).map { EngineMediaResource.Id($0) }, force: step["force"] as! Bool, notify: step["notify"] as! Bool)) { Int(($0 * 1000).rounded()) })
                observations.append(try run(resources.removeCachedResources(ids: [])) { Int(($0 * 1000).rounded()) })
            case "totals":
                observations.append([try host.first(resources.storageTotalSize()), try host.first(resources.cacheStorageTotalSize())])
            case "index":
                box.storageBox.batchAdd(items: [(reference: StorageBox.Reference(peerId: 11, messageNamespace: 0, messageId: 1), id: Data((step["id"] as! String).utf8), contentType: MediaResourceUserContentType.file.rawValue, size: (step["size"] as! NSNumber).int64Value)])
            case "resetIndex":
                resources.resetStorageIndex()
            case "identity":
                let first = engineResource(step)
                let second = EngineMediaResource(first._asResource())
                let other = EngineMediaResource(LocalFileMediaResource(fileId: 999))
                observations.append([
                    first.id.stringRepresentation,
                    first.id == EngineMediaResource.Id(first._asResource().id),
                    first.id == other.id,
                    first == second,
                    first == other,
                    Set([first.id, second.id, other.id]).count
                ] as [Any])
            case "values":
                let priority: EngineMediaResource.ByteRange.Priority = .elevated
                let range = EngineMediaResource.ByteRange(range: 3 ..< 9, priority: priority)
                let parameters = MediaResourceFetchParameters(tag: nil, info: nil, location: nil, contentType: MediaResourceUserContentType.story, isRandomAccessAllowed: false)
                let data = EngineMediaResource.ResourceData(path: "/fixture", availableSize: 5, isComplete: false)
                let copied = EngineMediaResource.ResourceData(MediaResourceData(path: "/copied", offset: 4, size: 6, complete: true))
                resources.cancelInteractiveResourceFetch(id: EngineMediaResource.Id("nothing"))
                resources.pushPriorityDownload(resourceId: "nothing", priority: 2).dispose()
                resources.pushPriorityDownload(resourceId: "nothing").dispose()
                observations.append([
                    "range": [range.range.lowerBound, range.range.upperBound, range.priority == .elevated] as [Any],
                    "parameters": [parameters.contentType, parameters.isRandomAccessAllowed] as [Any],
                    "data": [data.storagePath, data.path, data.availableSize, data.isComplete, data.mediaResourceData.path, data.mediaResourceData.size] as [Any],
                    "copied": [copied.storagePath, copied.availableSize, copied.isComplete, copied.mediaResourceData.offset] as [Any],
                    "throughput": [resources.downloadThroughputEstimate(isWifi: true) == nil, resources.downloadThroughputEstimate(isWifi: false) == nil],
                    "icons": try host.first(resources.applicationIcons()).icons.count
                ] as [String: Any])
            case "http":
                observations.append(try run(resources.httpData(url: step["url"] as! String, preserveExactUrl: step["preserve"] as! Bool)) { engineText($0) })
            case "albumCover":
                var file: FileMediaReference?
                if step["document"] as? Bool ?? false {
                    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: 71, accessHash: 72, size: nil, fileReference: Data([1, 2, 3]), fileName: nil)
                    file = .standalone(media: TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 71), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [], alternativeRepresentations: []))
                }
                let signal = resources.fetchAlbumCover(file: file, title: step["title"] as! String, performer: step["performer"] as! String, isThumbnail: step["thumbnail"] as! Bool)
                observations.append(try run(signal) { value -> Any in
                    guard case let .moveTempFile(temporary) = value else {
                        return "unexpected"
                    }
                    let data = (try? Data(contentsOf: URL(fileURLWithPath: temporary.path))) ?? Data()
                    return ["file", data.count, data.count > 64 ? engineHex(data.prefix(8)) + ".." + engineHex(data.suffix(8)) : engineHex(data)] as [Any]
                })
                observations.append(engine.payloads("upload.getWebFile").map(engineHex))
            case "preUpload":
                let completed = DispatchSemaphore(value: 0)
                let path = scratch + "/upload"
                let content = Data((step["data"] as! String).utf8)
                try content.write(to: URL(fileURLWithPath: path))
                let disposable = resources.preUpload(id: (step["id"] as! NSNumber).int64Value, encrypt: false, tag: nil, source: .single(EngineMediaResource.ResourceData(path: path, availableSize: Int64(content.count), isComplete: true)), onComplete: {
                    completed.signal()
                })
                observations.append(completed.wait(timeout: .now() + 5) == .success)
                observations.append(engine.payloads("upload.saveFilePart").map { payload in
                    engineHex(payload.prefix(4)) + "|" + engineHex(payload.dropFirst(12))
                })
                disposable.dispose()
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
