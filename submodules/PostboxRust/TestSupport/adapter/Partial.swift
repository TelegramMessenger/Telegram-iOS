import Foundation
@testable import Postbox
import SwiftSignalKit

private struct PartialProbeItem: MediaResourceDataFetchCopyLocalItem {
    let payload: Data?
    func copyTo(url: URL) -> Bool {
        guard let payload else { return false }
        do { try payload.write(to: url); return true } catch { return false }
    }
}

private let partialProbeTemp: TempBox = {
    TempBox.initializeShared(basePath: directory + "/partial-temp", processType: "fixture", launchSpecificId: 1)
    return TempBox.shared
}()

private func partialMapState(_ manager: MediaBoxFileManager, _ path: String) -> Any {
    guard let map = try? MediaBoxFileMap.read(manager: manager, path: path) else { return NSNull() }
    return [map.sum, map.truncationSize as Any, map.ranges.ranges.map { [$0.lowerBound, $0.upperBound] }] as [Any]
}

private final class PartialProbeSession {
    let queue: Queue
    let manager: MediaBoxFileManager
    let encryption = MediaBoxEncryption()
    let complete: String
    let part: String
    let meta: String
    var context: MediaBoxFileContextV2Impl!
    var stream: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
    var request: Disposable?
    var messages: [String] = []
    var output: [Any] = []

    init(mode: String, queue: Queue, root: String) {
        self.queue = queue
        manager = MediaBoxFileManager(queue: queue)
        complete = root + "/data"
        part = complete + "_partial"
        meta = part + ".meta"
        if mode != "plain" {
            let value: UInt8 = mode == "wrong" ? 12 : 11
            encryption.keyProvider = {
                mode == "locked" ? nil : MediaBoxEncryptionKey(id: UInt32(value), key: Data(repeating: value, count: 32))
            }
            encryption.encryptsWrites = mode != "disabled"
        }
        MediaBoxEncryptionRegistry.register(basePath: root, encryption: encryption)
        context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil, resourceId: Data("fixture".utf8),
            path: complete, partialPath: part, metaPath: meta, encryption: encryption)
    }

    func close() {
        request?.dispose()
        request = nil
        stream = nil
        context = nil
    }

    func begin(_ range: Range<Int64>?) {
        request?.dispose()
        stream = nil
        let fetch: (Signal<[(Range<Int64>,MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError> = { [unowned self] _ in
            Signal { subscriber in
                self.messages.append("started")
                self.stream = subscriber
                return EmptyDisposable
            }
        }
        let error: (MediaResourceDataFetchError) -> Void = { [unowned self] _ in self.messages.append("error") }
        let completed: () -> Void = { [unowned self] in self.messages.append("done") }
        if let range {
            request = context.fetched(range: range, priority: .default, fetch: fetch, error: error, completed: completed)
        } else {
            request = context.fetchedFullRange(fetch: fetch, error: error, completed: completed)
        }
    }

    func apply(_ a: [Any]) {
        let fm = FileManager.default
        func number(_ i: Int) -> Int64 { (a[i] as! NSNumber).int64Value }
        switch a[0] as! String {
        case "begin": begin(a.count == 3 ? number(1)..<number(2) : nil)
        case "events":
            output.append(messages)
            messages.removeAll()
        case "ranges":
            let observation = context.rangeStatus(next: { [unowned self] set in
                self.output.append(set.ranges.map { [$0.lowerBound, $0.upperBound] })
            }, completed: {})
            observation.dispose()
        case "data":
            let observation = context.data(range: number(1)..<number(2), waitUntilAfterInitialFetch: false) { [unowned self] value in
                let data = MediaBoxContent.read(path: value.storagePath, offset: value.offset, count: value.size)
                self.output.append([value.complete, value.offset, value.size, data.map(hex) as Any] as [Any])
            }
            observation.dispose()
        case "status":
            var values: [String] = []
            let observation = context.status(next: { status in
                switch status {
                case .Local: values.append("local")
                case .Remote: values.append("remote")
                case .Fetching: values.append("fetching")
                case .Paused: values.append("paused")
                }
            }, completed: { values.append("done") }, size: nil)
            observation.dispose()
            output.append(values)
        case "store":
            let data = bytes(a[2] as! String)
            context.internalStore(data: data, range: number(1)..<(number(1) + Int64(data.count)))
        case "push":
            let data = bytes(a[2] as! String)
            let range = a.count == 6 ? number(4)..<number(5) : 0..<Int64(data.count)
            stream?.putNext(.dataPart(resourceOffset: number(1), data: data, range: range, complete: a[3] as! Bool))
        case "reset": stream?.putNext(.reset)
        case "size": stream?.putNext(.resourceSizeUpdated(number(1)))
        case "header":
            let data = bytes(a[1] as! String)
            stream?.putNext(.replaceHeader(data: data, range: 0..<Int64(data.count)))
        case "copy": stream?.putNext(.copyLocalItem(PartialProbeItem(payload: (a[1] as? String).map(bytes))))
        case "move", "temp":
            let temporary = a[0] as! String == "temp" ? partialProbeTemp.tempFile(fileName: "source") : nil
            let path = temporary?.path ?? (complete + ".source")
            if let input = a[1] as? String { try! bytes(input).write(to: URL(fileURLWithPath: path)) }
            if let temporary { stream?.putNext(.moveTempFile(file: temporary)) }
            else { stream?.putNext(.moveLocalFile(path: path)) }
        case "block":
            try! fm.createDirectory(atPath: part + ((a[1] as! Bool) ? ".mbrotate" : ""), withIntermediateDirectories: true)
        case "repair":
            try! fm.removeItem(atPath: part + ((a[1] as! Bool) ? ".mbrotate" : ""))
        case "shorten":
            let file = FileHandle(forWritingAtPath: part)!
            file.truncateFile(atOffset: UInt64(number(1)))
            file.closeFile()
        case "meta":
            if let input = a.last as? String, a.count == 2 { try! bytes(input).write(to: URL(fileURLWithPath: meta)) }
            output.append(partialMapState(manager, meta))
        case "state":
            output.append([fm.fileExists(atPath: part), fm.fileExists(atPath: meta), fm.fileExists(atPath: complete),
                           MediaBoxContent.isEncrypted(path: part), MediaBoxContent.isEncrypted(path: complete)])
        case "read": output.append(MediaBoxContent.read(path: complete).map(hex) as Any)
        case "late":
            guard let old = stream else { return }
            let emitted = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                old.putNext(.dataPart(resourceOffset: 0, data: Data([255]), range: 0..<1, complete: true))
                old.putError(.generic)
                emitted.signal()
            }
            guard emitted.wait(timeout: .now() + 5) == .success else { fatalError("late fetch timeout") }
            begin(nil)
        default: fatalError("unknown partial action")
        }
    }
}

func partialProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/partial-fixture"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let queue = box.mediaBox.dataQueue
    let session = PartialProbeSession(mode: op[1] as! String, queue: queue, root: root)
    for item in op.dropFirst(2) {
        queue.sync { session.apply(item as! [Any]) }
    }
    queue.sync { session.close() }
    return session.output
}
