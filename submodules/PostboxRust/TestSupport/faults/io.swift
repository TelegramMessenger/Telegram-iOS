import Foundation
import SwiftSignalKit
@testable import Postbox

private let ioKey = MediaBoxEncryptionKey(id: 47, key: Data(repeating: 47, count: 32))!

private func ioInput(_ value: Any) -> Data {
    return Data((value as! [NSNumber]).map(\.uint8Value))
}

private func ioBytes(_ data: Data?) -> Any {
    return data.map { $0.map(Int.init) as Any } ?? NSNull()
}

private func ioDiskBytes(_ path: String) -> Any {
    return ioBytes(FileManager.default.contents(atPath: path))
}

private func ioContent(_ result: MediaBoxFileReader.OpenResult) -> Any {
    guard case let .reader(reader) = result else { return NSNull() }
    return [reader.isEncrypted, ioBytes(reader.readAll())] as [Any]
}

private func ioExport(_ root: String, _ op: [Any]) throws -> [Any] {
    let source = root + "/source"
    let target = root + "/target"
    try ioInput(op[2]).write(to: URL(fileURLWithPath: source))
    try ioInput(op[3]).write(to: URL(fileURLWithPath: target))
    let result = MediaBoxContent.export(path: source, to: target)
    return [result, ioDiskBytes(source), ioDiskBytes(target),
            try FileManager.default.contentsOfDirectory(atPath: root).sorted()]
}

private func ioMigration(_ root: String, _ op: [Any]) throws -> [Any] {
    let files = FileManager.default
    let media = MediaBox(basePath: root, isMainProcess: false)
    let storageReady = DispatchSemaphore(value: 0)
    let storage = combineLatest(media.storageBox.get(ids: []), media.cacheStorageBox.get(ids: [])).start(next: { _ in
        storageReady.signal()
    })
    guard storageReady.wait(timeout: .now() + 5) == .success else { fatalError("Media storage initialization timed out") }
    storage.dispose()
    let paths = media.storePathsForId(MediaResourceId("source"))
    let metadata = paths.partial + ".meta"
    let payload = ioInput(op[2])
    try payload.write(to: URL(fileURLWithPath: paths.partial))
    let map = MediaBoxFileMap()
    map.fill(0..<Int64(payload.count))
    let manager = MediaBoxFileManager(queue: nil)
    withExtendedLifetime(manager) {
        map.serialize(manager: manager, to: metadata)
    }
    let originalMetadata = ioDiskBytes(metadata)
    let modifiedAt = Date(timeIntervalSince1970: (op[3] as! NSNumber).doubleValue)
    try files.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: paths.partial)
    media.encryptionKeyProvider = { ioKey }
    media.encryptWrites = true

    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
    let commits = Atomic<Int>(value: 0)
    let response = Atomic<MediaBoxEncryptionMigrationResult?>(value: nil)
    let finished = DispatchSemaphore(value: 0)
    media.migrateExistingFilesToEncryption(now: (op[4] as! NSNumber).intValue, willCommit: { _ in
        _ = commits.modify { $0 + 1 }
    }, completion: { result in
        _ = response.swap(result)
        finished.signal()
    })
    guard finished.wait(timeout: .now() + 5) == .success else { fatalError("Media migration timed out") }
    let result = response.with { $0! }
    return [[result.encrypted, result.failed, result.deferred, result.removedStalePartials],
            commits.with { $0 }, ioContent(media.contentReader(path: paths.partial)),
            ioDiskBytes(paths.partial), originalMetadata, ioDiskBytes(metadata),
            files.fileExists(atPath: paths.partial + ".mbcopy"), files.fileExists(atPath: paths.complete)]
}

private func ioOverlap(_ root: String, _ op: [Any]) -> [Any] {
    let queue = Queue(name: "PostboxFault.Overlap")
    return queue.queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let encryption = MediaBoxEncryption()
        encryption.keyProvider = { ioKey }
        encryption.encryptsWrites = true
        let complete = root + "/source"
        let partial = complete + "_partial"
        let metadata = partial + ".meta"
        let context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
            resourceId: Data(), path: complete, partialPath: partial, metaPath: metadata, encryption: encryption)!

        func snapshot() -> [Any] {
            let ranges = (try? MediaBoxFileMap.read(manager: manager, path: metadata))?.ranges.ranges
            let coordinates = ranges.map { $0.map { [$0.lowerBound, $0.upperBound] } as Any } ?? NSNull()
            return [ioContent(encryption.openReader(path: partial)), ioDiskBytes(partial),
                    coordinates, ioDiskBytes(metadata)]
        }

        let original = ioInput(op[2])
        context.internalStore(data: original, range: 0..<Int64(original.count))
        let before = snapshot()
        let offset = (op[3] as! NSNumber).int64Value
        let replacement = ioInput(op[4])
        context.internalStore(data: replacement, range: offset..<(offset + Int64(replacement.count)))
        let after = snapshot()
        let files = FileManager.default
        return [before, after, files.fileExists(atPath: partial + ".mbrotate"), files.fileExists(atPath: complete)]
    }
}

func ioFault(_ op: [Any]) -> [Any] {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).path
    try! files.createDirectory(atPath: root, withIntermediateDirectories: false)
    defer { try! files.removeItem(atPath: root) }
    switch op[1] as! String {
    case "export": return try! ioExport(root, op)
    case "migration": return try! ioMigration(root, op)
    case "overlap": return ioOverlap(root, op)
    default: fatalError("Unknown Postbox I/O fault operation")
    }
}
