import Foundation
@testable import Postbox
import SwiftSignalKit

private final class FetchProbeResource: MediaResource {
    let id = MediaResourceId("probe-fetch")
    var size: Int64? { nil }
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct FetchProbeVariant: CachedMediaResourceRepresentation {
    let uniqueId = "preview"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool { uniqueId == to.uniqueId }
}

private struct FetchProbeCopy: MediaResourceDataFetchCopyLocalItem {
    let data: Data?
    func copyTo(url: URL) -> Bool {
        guard let data else { return false }
        do {
            try data.write(to: url)
            return true
        } catch { return false }
    }
}

private final class FetchProbeSession {
    let media = box.mediaBox
    let resource = FetchProbeResource()
    var streams: [Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>] = []
    var previews: [Subscriber<CachedMediaResourceRepresentationResult, NoError>] = []
    var logs: [String: [Any]] = [:]
    var active: [String: Disposable] = [:]

    func record(_ channel: String, _ event: Any) {
        logs[channel, default: []].append(event)
    }

    func observe(_ channel: String, _ signal: Signal<MediaResourceData, NoError>) {
        active[channel] = signal.start(next: { [self] data in
            let value: [Any] = [data.complete, data.size, data.size == 0 ? NSNull() : data.read().map(hex) as Any]
            record(channel, value)
        }, completed: { [self] in record(channel, "done") })
    }

    func run(_ actions: [[Any]]) -> [Any] {
        var reads: [Any] = []
        media.fetchResource = { [self] _, requests, _ in
            Signal { subscriber in
                let index = self.streams.count
                self.streams.append(subscriber)
                let watch = requests.start(next: { ranges in
                    self.record("requests", ranges.map { [$0.0.lowerBound, $0.0.upperBound, Int64($0.1.rawValue)] })
                })
                return ActionDisposable {
                    watch.dispose()
                    self.record("disposed", index)
                }
            }
        }
        media.fetchCachedResourceRepresentation = { [self] _, _ in
            Signal { subscriber in
                let index = self.previews.count
                self.previews.append(subscriber)
                return ActionDisposable { self.record("previewDisposed", index) }
            }
        }
        defer {
            for disposable in active.values { disposable.dispose() }
            active.removeAll()
            streams.removeAll()
            previews.removeAll()
            media.fetchResource = nil
            media.fetchCachedResourceRepresentation = nil
        }
        for a in actions {
            func n(_ i: Int) -> Int64 { (a[i] as! NSNumber).int64Value }
            func key() -> String { a[1] as! String }
            switch a[0] as! String {
            case "ranges":
                active["ranges"] = media.resourceRangesStatus(resource).start(next: { [self] ranges in
                    record("ranges", ranges.ranges.map { [$0.lowerBound, $0.upperBound] })
                }, completed: { [self] in record("ranges", "done") })
            case "status":
                let size = (a[1] as? NSNumber)?.int64Value
                active["status"] = media.fileContexts[resource.id]!.status(next: { [self] status in
                    switch status {
                    case let .Remote(progress): record("status", ["remote", progress] as [Any])
                    case let .Fetching(isActive, progress): record("status", ["fetching", isActive, progress] as [Any])
                    case let .Paused(progress): record("status", ["paused", progress] as [Any])
                    case .Local: record("status", "local")
                    }
                }, completed: { [self] in record("status", "done") }, size: size)
            case "full":
                let channel = key()
                active[channel] = media.fetchedResource(resource, parameters: nil, implNext: true).start(next: { [self] source in
                    record(channel, source == .local ? "local" : "remote")
                }, error: { [self] _ in record(channel, "error") }, completed: { [self] in record(channel, "done") })
            case "range":
                let channel = key()
                let params = MediaResourceFetchParameters(tag: nil, info: nil, location: nil, contentType: 0, isRandomAccessAllowed: a[5] as! Bool)
                active[channel] = media.fetchedResourceData(resource, in: n(2)..<n(3), priority: MediaBoxFetchPriority(rawValue: Int32(n(4)))!, parameters: params)
                    .start(error: { [self] _ in record(channel, "error") }, completed: { [self] in record(channel, "done") })
            case "observe":
                let wait = a[3] as! Bool
                let option: ResourceDataRequestOption = a[2] as! Bool ? .incremental(waitUntilFetchStatus: wait) : .complete(waitUntilFetchStatus: wait)
                observe(key(), media.resourceData(resource, option: option, attemptSynchronously: true))
            case "cancel": media.cancelInteractiveResourceFetch(resource)
            case "stop": active.removeValue(forKey: key())?.dispose()
            case "fail": streams.last?.putError(.generic)
            case "reset": streams.last?.putNext(.reset)
            case "size": streams.last?.putNext(.resourceSizeUpdated(n(1)))
            case "progress": streams.last?.putNext(.progressUpdated((a[1] as! NSNumber).floatValue))
            case "part":
                let data = bytes(a[2] as! String)
                let index = a.count > 4 ? Int(n(4)) : streams.count - 1
                streams[index].putNext(.dataPart(resourceOffset: n(1), data: data, range: 0..<Int64(data.count), complete: a[3] as! Bool))
            case "header":
                let data = bytes(key())
                streams.last?.putNext(.replaceHeader(data: data, range: 0..<Int64(data.count)))
            case "copy": streams.last?.putNext(.copyLocalItem(FetchProbeCopy(data: (a[1] as? String).map(bytes))))
            case "move", "previewFile":
                let path = directory + "/fixture-transfer"
                try! bytes(key()).write(to: URL(fileURLWithPath: path))
                if a[0] as! String == "move" {
                    streams.last?.putNext(.moveLocalFile(path: path))
                } else {
                    previews.last?.putNext(.temporaryPath(path))
                }
                reads.append(FileManager.default.fileExists(atPath: path))
            case "preview":
                observe(key(), media.cachedResourceRepresentation(resource, representation: FetchProbeVariant(), pathExtension: a[3] as? String,
                    complete: a[2] as! Bool, fetch: true, attemptSynchronously: true))
            case "append": previews.last?.putNext(.data(bytes(key())))
            case "clear": previews.last?.putNext(.reset)
            case "finish": previews.last?.putNext(.done)
            case "counts": reads.append([streams.count, previews.count])
            case "events": reads.append(logs.removeValue(forKey: key()) ?? [])
            case "read": reads.append(MediaBoxContent.read(path: media.storePathsForId(resource.id).complete).map(hex) as Any)
            default: fatalError("unknown fetch operation")
            }
        }
        return reads
    }
}

private func fetchReentry(_ payload: Data) -> [Any] {
    let queue = box.mediaBox.dataQueue
    let path = directory + "/reentry"
    let manager = MediaBoxFileManager(queue: queue)
    var context: MediaBoxFileContextV2Impl!
    let pipe = ValuePipe<MediaResourceDataFetchResult>()
    var pending: [Int: Disposable] = [:]
    var completions: [Int] = []
    var errors: [Int] = []
    queue.sync {
        context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
            resourceId: Data("reentry".utf8), path: path, partialPath: path + ".part", metaPath: path + ".meta")!
        for i in payload.indices {
            pending[i] = context.fetched(range: Int64(i)..<Int64(i+1), priority: .default, fetch: { _ in
                pipe.signal() |> castError(MediaResourceDataFetchError.self)
            }, error: { _ in errors.append(i) }, completed: {
                completions.append(i)
                pending.removeValue(forKey: i)?.dispose()
            })
        }
    }
    pipe.putNext(.dataPart(resourceOffset: 0, data: payload, range: 0..<Int64(payload.count), complete: false))
    queue.sync {}
    queue.sync {}
    var output: [Any] = []
    queue.sync {
        let result: [Any] = [completions.sorted(), errors.sorted(), pending.count]
        for disposable in pending.values { disposable.dispose() }
        context = nil
        output = result
    }
    withExtendedLifetime(manager) {}
    return output
}

func fetchProbe(_ op: [Any]) -> [Any] {
    var reads: [Any] = []
    if op[1] as? String == "reentry" {
        return fetchReentry(bytes(op[2] as! String))
    }
    box.mediaBox.dataQueue.sync {
        reads = FetchProbeSession().run(Array(op.dropFirst()) as! [[Any]])
    }
    return reads
}
