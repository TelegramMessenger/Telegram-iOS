import Foundation
import SwiftSignalKit
@testable import Postbox

private func partialNextFullPath(_ root: String, linkToMap: Bool) -> [Any] {
    let fileManager = FileManager.default
    let partial = root + "/partial"
    let meta = partial + ".meta"
    let complete = root + "/complete"
    if linkToMap {
        try! fileManager.createSymbolicLink(atPath: complete, withDestinationPath: meta)
    }

    let queue = Queue(name: "partial-next.full-path")
    var result: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
            resourceId: Data("partial-next-full-path".utf8), path: complete, partialPath: partial, metaPath: meta)!
        let originallyExists = fileManager.fileExists(atPath: complete)
        var fetchEvents: [String] = []
        let fetch = context.fetchedFullRange(fetch: { _ in
            Signal { _ in
                fetchEvents.append("started")
                return EmptyDisposable
            }
        }, error: { _ in fetchEvents.append("error") }, completed: { fetchEvents.append("completed") })
        let existsAfterFetch = fileManager.fileExists(atPath: complete)
        fetch.dispose()
        if linkToMap {
            try! fileManager.removeItem(atPath: complete)
        }

        var statusEvents: [String] = []
        context.status(next: { status in
            switch status {
            case .Local: statusEvents.append("local")
            case .Remote: statusEvents.append("remote")
            case .Fetching: statusEvents.append("fetching")
            case .Paused: statusEvents.append("paused")
            }
        }, completed: { statusEvents.append("completed") }, size: nil).dispose()
        result = [originallyExists, fetchEvents, existsAfterFetch, fileManager.fileExists(atPath: meta), statusEvents]
    }
    return result
}

private func partialNextInitialFetch(_ root: String) -> [Any] {
    let media = box.mediaBox
    let queue = media.dataQueue
    var result: [Any] = []
    queue.sync {
        let partial = root + "/partial"
        let legacy = MediaBoxPartialFile(queue: queue, manager: media.dataFileManager, storageBox: media.storageBox,
            resourceId: Data("partial-next-initial-fetch".utf8), path: partial, metaPath: partial + ".meta",
            completePath: root + "/complete", completed: { _ in result.append("file completed") })!

        var stream: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        let fetch = legacy.fetched(range: 8..<10, priority: .default, fetch: { _ in
            Signal { subscriber in
                stream = subscriber
                return EmptyDisposable
            }
        }, error: { _ in result.append("fetch error") }, completed: { result.append("fetch completed") })

        func record(_ request: String, _ data: MediaResourceData) {
            let paths = [data.storagePath, partial].map { $0.hasPrefix(root + "/") ? String($0.dropFirst(root.count + 1)) : "/" + $0 }
            result.append([request, paths, data.offset, data.size, data.complete] as [Any])
        }

        let first = legacy.data(range: 2..<4, waitUntilAfterInitialFetch: true) { data in
            record("first", data)
            result.append("before first fetch event")
            stream?.putNext(.progressUpdated(0.25))
            result.append("after first fetch event")
        }
        let second = legacy.data(range: 3..<4, waitUntilAfterInitialFetch: true) { data in
            record("second", data)
        }
        let missing = legacy.data(range: 5..<7, waitUntilAfterInitialFetch: true) { data in
            record("missing", data)
        }

        result.append("before write")
        legacy.write(offset: 2, data: Data([0x11, 0x22]), dataRange: 0..<2)
        result.append("after write")
        stream?.putNext(.progressUpdated(0.5))
        result.append("after second fetch event")

        missing.dispose()
        second.dispose()
        first.dispose()
        fetch.dispose()
    }
    return result
}

func partialnextProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/partial-next-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    switch op[1] as! String {
    case "full-path": return partialNextFullPath(root, linkToMap: op[2] as! Bool)
    case "initial-fetch": return partialNextInitialFetch(root)
    default: fatalError("unknown partial next operation")
    }
}
