import Foundation
import SwiftSignalKit
@testable import Postbox

private let fixtureMediaKey = MediaBoxEncryptionKey(id: 5, key: Data((0..<32).map { UInt8($0 * 3 + 1) }))!

private func encryptionPayload(count: Int, seed: UInt32) -> Data {
    var state = seed
    return Data((0..<count).map { _ in
        state = state &* 1_664_525 &+ 1_013_904_223
        return UInt8(truncatingIfNeeded: state >> 24)
    })
}

private func encryptionObservation(_ result: MediaBoxFileReader.OpenResult, ranges: [[Int]]? = nil) -> [Any] {
    switch result {
    case .missing: return ["missing"]
    case .unavailable: return ["unavailable"]
    case let .reader(reader):
        let size = (try? FileManager.default.attributesOfItem(atPath: reader.path)[.size]) ?? NSNull()
        let content: Any
        if let ranges {
            content = ranges.map { hex(reader.readData(offset: Int64($0[0]), count: $0[1])) }
        } else {
            content = reader.readAll().map { hex($0) as Any } ?? NSNull()
        }
        return [reader.isEncrypted ? "encrypted" : "plain", reader.contentSize, size, content]
    }
}

private func encryptedFileProbe(_ op: [Any], root: String) -> [Any] {
    let action = op[1] as! String
    let path = root + "/" + hex(Data((op[2] as! String).utf8))
    let storage = MediaBoxEncryption()
    storage.keyProvider = { action == "locked" ? nil : fixtureMediaKey }
    storage.encryptsWrites = true

    switch action {
    case "write":
        return [storage.writeEncrypted(data: bytes(op[3] as! String), to: path,
            cipher: storage.writeCipher()!, atomic: op[4] as! Bool)]
    case "stream":
        let source = path + ".source"
        defer { try? FileManager.default.removeItem(atPath: source) }
        let payload = encryptionPayload(count: op[3] as! Int, seed: (op[4] as! NSNumber).uint32Value)
        try! payload.write(to: URL(fileURLWithPath: source))
        return [storage.encryptFile(from: source, to: path, cipher: storage.writeCipher()!),
            FileManager.default.fileExists(atPath: path + ".mbtmp")]
    case "read", "locked":
        let ranges = op.count == 4 ? op[3] as? [[Int]] : nil
        return encryptionObservation(storage.openReader(path: path), ranges: ranges)
    case "export":
        let output = path + ".export"
        defer { try? FileManager.default.removeItem(atPath: output) }
        let exported = storage.decryptFile(from: path, to: output)
        return [exported, FileManager.default.contents(atPath: output).map { hex($0) as Any } ?? NSNull()]
    default: fatalError("unknown encrypted file action")
    }
}

private func mediaMigrationProbe(_ op: [Any], root: String) -> [Any] {
    let fileManager = FileManager.default
    let action = op[2] as! String
    let media = MediaBox(basePath: root, isMainProcess: false)
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.get(ids: []))
        _ = first(media.cacheStorageBox.get(ids: []))
    }
    let primary = MediaResourceId("first")
    let secondary = MediaResourceId("second")
    let busy = MediaResourceId("busy")
    let partial = MediaResourceId("sparse")
    let primaryPath = media.storePathsForId(primary).complete
    let linkedPath = primaryPath + ".jpg"
    let secondaryPath = media.storePathsForId(secondary).complete
    let busyPath = media.storePathsForId(busy).complete
    let partialPath = media.storePathsForId(partial).partial
    let representation = media.cachedRepresentationStoragePathForId("first", representationId: "thumb", keepDuration: .general)

    func sharesInode() -> Bool {
        guard let original = try? fileManager.attributesOfItem(atPath: primaryPath),
              let alias = try? fileManager.attributesOfItem(atPath: linkedPath) else { return false }
        return original[.systemNumber] as? NSNumber == alias[.systemNumber] as? NSNumber
            && original[.systemFileNumber] as? NSNumber == alias[.systemFileNumber] as? NSNumber
    }

    func scratchFiles() -> Int {
        [root, root + "/cache", root + "/short-cache"].reduce(0) { count, path in
            let names = (try? fileManager.contentsOfDirectory(atPath: path)) ?? []
            return count + names.filter { $0.hasSuffix(".mbcopy") || $0.hasSuffix(".mbtmp") }.count
        }
    }

    switch action {
    case "seed":
        media.storeResourceData(primary, data: bytes(op[3] as! String), synchronous: true)
        media.storeResourceData(secondary, data: bytes(op[4] as! String), synchronous: true)
        let alias = media.completedResourceStoragePath(id: primary, pathExtension: "jpg")
        let stored = first(Signal<String, NoError> { subscriber in
            media.storeCachedResourceRepresentation("first", representationId: "thumb", keepDuration: .general,
                data: bytes(op[5] as! String)) { path in
                subscriber.putNext(path)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        })
        return [alias == linkedPath, stored == representation, sharesInode()]
    case "seed-busy":
        media.storeResourceData(busy, data: bytes(op[3] as! String), synchronous: true)
        return []
    case "seed-partial":
        let head = bytes(op[3] as! String)
        let tail = bytes(op[4] as! String)
        let far: Int64 = 2 * 1024 * 1024
        media.storeResourceData(partial, range: 0..<Int64(head.count), data: head)
        media.storeResourceData(partial, range: far..<(far + Int64(tail.count)), data: tail)
        return []
    case "age-partial":
        let date = Date(timeIntervalSinceNow: -2 * 60 * 60)
        try! fileManager.setAttributes([.modificationDate: date], ofItemAtPath: partialPath)
        return []
    default: break
    }

    media.encryptionKeyProvider = { fixtureMediaKey }
    switch action {
    case "run":
        media.encryptWrites = op[3] as! Bool
        let replacement = op.count == 5 ? bytes(op[4] as! String) : nil
        let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
            media.migrateExistingFilesToEncryption(willCommit: { path in
                if let replacement, path == busyPath {
                    try! replacement.write(to: URL(fileURLWithPath: path), options: .atomic)
                }
            }) { result in
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        })
        return [result.encrypted, result.alreadyEncrypted + result.unchanged, result.deferred, result.failed,
            result.removedStalePartials, result.removedUnreadable, scratchFiles()]
    case "read":
        let paths = [primaryPath, linkedPath, secondaryPath, representation]
        return [paths.map { encryptionObservation(media.contentReader(path: $0)) }, sharesInode()]
    case "read-busy":
        return encryptionObservation(media.contentReader(path: busyPath))
    case "read-partial":
        return encryptionObservation(media.contentReader(path: partialPath), ranges: op[3] as? [[Int]])
    default: fatalError("unknown media migration action")
    }
}

func encryptionProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/encryption-probe"
    if op[1] as! String == "migration" {
        return mediaMigrationProbe(op, root: root + "/media")
    }
    let files = root + "/files"
    try! FileManager.default.createDirectory(atPath: files, withIntermediateDirectories: true)
    return encryptedFileProbe(op, root: files)
}
