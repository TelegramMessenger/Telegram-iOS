import Foundation
import SwiftSignalKit
@testable import Postbox

private let fileGapKey = MediaBoxEncryptionKey(id: 51, key: Data(repeating: 18, count: 32))!
private let fileGapPreviousKey = MediaBoxEncryptionKey(id: 50, key: Data(repeating: 17, count: 32))!

private func fileGapWrite(_ path: String, _ data: Data) {
    try! data.write(to: URL(fileURLWithPath: path))
}

private func fileGapHex(_ data: Data?) -> Any {
    data.map { hex($0) as Any } ?? NSNull()
}

private func fileGapStorage() -> MediaBoxEncryption {
    let storage = MediaBoxEncryption()
    storage.keyProvider = { fileGapKey }
    storage.encryptsWrites = true
    return storage
}

private func fileGapMedia(root: String) -> MediaBox {
    let media = MediaBox(basePath: root + "/media", isMainProcess: false)
    media.encryptionKeyProvider = { fileGapKey }
    media.encryptWrites = true
    return media
}

private func fileGapDrain(_ media: MediaBox) {
    media.dataQueue.sync {}
    _ = first(media.storageBox.get(ids: []))
    _ = first(media.cacheStorageBox.get(ids: []))
}

private func fileGapMigration(_ media: MediaBox, willCommit: ((String) -> Void)? = nil) -> [Any] {
    let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
        media.migrateExistingFilesToEncryption(willCommit: willCommit) { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    })
    return [result.encrypted, result.alreadyEncrypted, result.unchanged, result.deferred,
        result.failed, result.removedStalePartials, result.removedUnreadable, result.watermarkLag as Any]
}

private func fileGapFormat(_ path: String, media: MediaBox) -> [Any] {
    switch media.contentReader(path: path) {
    case .missing: return ["missing"]
    case .unavailable: return ["unavailable"]
    case let .reader(reader): return [reader.isEncrypted ? "encrypted" : "plain", fileGapHex(reader.readAll())]
    }
}

private func fileGapCopyErrors(root: String) -> [Any] {
    let fm = FileManager.default
    let storage = fileGapStorage()
    let cipher = storage.writeCipher()!
    let plain = root + "/plain"
    let sealed = root + "/sealed"
    let missing = root + "/absent/item"
    let blocked = root + "/blocked"
    let staging = root + "/staging"
    let destination = root + "/destination"
    let empty = root + "/empty"
    let emptySealed = root + "/empty-sealed"
    let payload = bytes("aabbcc")
    fileGapWrite(plain, payload)
    fileGapWrite(empty, Data())
    try! fm.createDirectory(atPath: blocked, withIntermediateDirectories: true)
    try! fm.createDirectory(atPath: staging + ".mbtmp", withIntermediateDirectories: true)
    fileGapWrite(blocked + "/sentinel", bytes("01"))
    let initial = storage.writeEncrypted(data: payload, to: sealed, cipher: cipher, atomic: true)

    let writeFailures = [storage.writeEncrypted(data: payload, to: missing, cipher: cipher, atomic: true),
        storage.encryptFile(from: missing, to: destination, cipher: cipher),
        storage.encryptFile(from: plain, to: staging, cipher: cipher),
        storage.encryptFile(from: blocked, to: destination, cipher: cipher),
        storage.encryptFile(from: plain, to: blocked, cipher: cipher)]
    let decryptFailures = [storage.decryptFile(from: missing, to: destination),
        storage.decryptFile(from: sealed, to: blocked), storage.decryptFile(from: blocked, to: destination)]
    let failedFiles = [destination, destination + ".mbtmp", blocked + ".mbtmp", staging, staging + ".mbtmp"]
        .map { fm.fileExists(atPath: $0) }
    guard case let .reader(plainReader) = storage.openReader(path: plain),
          case let .reader(secureReader) = storage.openReader(path: sealed) else { return [] }
    let copies = [plainReader.copyPlainFile(to: plain), plainReader.copyPlainFile(to: missing), secureReader.copyPlainFile(to: destination)]
    let emptyWritten = storage.encryptFile(from: empty, to: emptySealed, cipher: cipher)
    return [initial, writeFailures, decryptFailures, failedFiles, copies,
        fileGapHex(fm.contents(atPath: blocked + "/sentinel")), emptyWritten, storage.contentSize(emptySealed) as Any]
}

private func fileGapReadEdges(root: String) -> [Any] {
    let storage = fileGapStorage()
    let cipher = storage.writeCipher()!
    let plain = root + "/plain"
    let longPlain = root + "/long-plain"
    let sealed = root + "/sealed"
    let interrupted = root + "/interrupted"
    let data = bytes("11223344")
    fileGapWrite(plain, data)
    fileGapWrite(longPlain, Data(repeating: 0x65, count: 86))
    let written = storage.writeEncrypted(data: data, to: sealed, cipher: cipher, atomic: true)
    let original = try! Data(contentsOf: URL(fileURLWithPath: sealed))
    fileGapWrite(interrupted, original.prefix(20))
    guard case let .reader(plainReader) = storage.openReader(path: plain),
          case let .reader(secureReader) = storage.openReader(path: sealed) else { return [] }
    let sizes: [Any] = [storage.contentSize(plain) as Any, storage.contentSize(longPlain) as Any,
        storage.contentSize(sealed) as Any, storage.contentSize(interrupted) as Any]
    let padded = [plainReader, secureReader].map { reader in
        [-1, 2, 4].map { hex(reader.readData(offset: Int64($0), count: 5)) }
    }
    let interruptedUnavailable: Bool
    if case .unavailable = storage.openReader(path: interrupted) { interruptedUnavailable = true } else { interruptedUnavailable = false }

    let handle = try! FileHandle(forWritingTo: URL(fileURLWithPath: plain))
    handle.truncateFile(atOffset: 2)
    handle.closeFile()
    let shortRead = fileGapHex(plainReader.readAll())
    let header = cipher.makeHeader()
    var futureVersion = Array(header.header)
    futureVersion[8] = 255
    var unchanged = data
    let invalidOffset = header.keystream.apply(&unchanged, at: -1)
    return [written, sizes, padded, interruptedUnavailable, shortRead,
        MediaBoxEncryptionKey(id: 51, key: Data()) == nil, MediaBoxFileCipher.hasSignature([]),
        cipher.keystream(header: []) != nil, cipher.keystream(header: futureVersion) != nil,
        invalidOffset, hex(unchanged)]
}

private func fileGapMarkers(root: String) -> [Any] {
    let fm = FileManager.default
    let marker = root + "/" + MediaBoxEncryption.migrationMarkerName
    let cipher = MediaBoxFileCipher(key: fileGapKey)
    let previous = MediaBoxFileCipher(key: fileGapPreviousKey)
    let sameIdOtherKey = MediaBoxFileCipher(key: MediaBoxEncryptionKey(id: fileGapKey.id, key: fileGapPreviousKey.key)!)
    func watermark(_ candidate: MediaBoxFileCipher? = nil, now: Int = 4000) -> Any {
        MediaBox.migrationWatermark(basePath: root, cipher: candidate ?? cipher, now: now) as Any
    }
    let missing = watermark()
    let written = MediaBox.writeMigrationWatermark(basePath: root, cipher: cipher, watermark: 3000)
    let values = [watermark(), watermark(now: 2999), watermark(previous), watermark(sameIdOtherKey)]
    let valid = try! Data(contentsOf: URL(fileURLWithPath: marker))
    fileGapWrite(marker, valid.prefix(8))
    let truncated = watermark()
    var future = valid
    future[8] = 255
    fileGapWrite(marker, future)
    let futureVersion = watermark()
    fileGapWrite(marker, cipher.unreadableScanMarker(watermark: 3000))
    let unrelated = watermark()
    let blocked = root + "/blocked"
    try! fm.createDirectory(atPath: blocked, withIntermediateDirectories: true)
    let markerFailures = [MediaBox.writeMarker(valid, to: root + "/absent/file"), MediaBox.writeMarker(valid, to: blocked)]

    let storage = MediaBoxEncryption()
    var calls = 0
    storage.keyProvider = {
        storage.keyProvider = { calls += 1; return fileGapKey }
        return fileGapPreviousKey
    }
    let providers = [storage.cipher()?.keyId, storage.cipher()?.keyId, storage.cipher()?.keyId, storage.keyProvider?()?.id]
    return [missing, written, values, truncated, futureVersion, unrelated, markerFailures,
        fm.fileExists(atPath: blocked + ".mbtmp"), providers as Any, calls]
}

private func fileGapScan(root: String) -> [Any] {
    let fm = FileManager.default
    let media = fileGapMedia(root: root)
    defer { fileGapDrain(media) }
    let source = media.storePathsForId(MediaResourceId("entry")).complete
    let marker = media.basePath + "/" + MediaBoxEncryption.migrationMarkerName
    fileGapWrite(source, bytes("000102"))
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    var environment = saved
    environment.isLocalVolume = { _ in true }
    environment.renameUpdatesChangeTime = { _ in true }
    environment.watermarkSlack = 2
    let wall = Int64(Date().timeIntervalSince1970) * 1_000_000_000
    environment.clock = { (wall, 0) }
    environment.readDirectoryEntry = { _ in
        errno = EIO
        return nil
    }
    MediaBox.migrationEnvironment = environment
    let incomplete: [Any] = [fileGapMigration(media), fm.fileExists(atPath: marker), fileGapFormat(source, media: media)]

    environment.readDirectoryEntry = saved.readDirectoryEntry
    MediaBox.migrationEnvironment = environment
    let repaired: [Any] = [fileGapMigration(media), fm.fileExists(atPath: marker), fileGapFormat(source, media: media)]

    environment.isLocalVolume = { _ in false }
    MediaBox.migrationEnvironment = environment
    let remote: [Any] = [fileGapMigration(media), fm.fileExists(atPath: marker)]

    environment.isLocalVolume = { _ in true }
    var calls = 0
    environment.clock = {
        calls += 1
        return calls == 1 ? (wall, 0) : (wall + 5_000_000_000, 0)
    }
    MediaBox.migrationEnvironment = environment
    let stepped: [Any] = [fileGapMigration(media), fm.fileExists(atPath: marker), calls]

    environment.isLocalVolume = { _ in false }
    environment.clock = {
        media.encryptionKeyProvider = { nil }
        return (wall, 0)
    }
    MediaBox.migrationEnvironment = environment
    let locked: [Any] = [fileGapMigration(media), fileGapFormat(source, media: media)]
    media.encryptionKeyProvider = { fileGapKey }
    return [incomplete, repaired, remote, stepped, locked, fileGapFormat(source, media: media),
        MediaBox.migrationDirectoriesShareDevice([root, root + "/missing"]),
        MediaBox.migrationDirectoriesShareDevice([root, source + "/child"]),
        MediaBox.isLocalVolume(root + "/missing"), MediaBox.renameUpdatesChangeTime(directory: root + "/missing")]
}

private func fileGapBusy(root: String) -> [Any] {
    let fm = FileManager.default
    let media = fileGapMedia(root: root)
    defer { fileGapDrain(media) }
    let stale = MediaResourceId("stale")
    let thumb = MediaResourceId("thumb")
    let suspended = MediaResourceId("suspended")
    let partial = media.storePathsForId(stale).partial
    let preview = media.cachedRepresentationStoragePathForId("thumb", representationId: "small", keepDuration: .general)
    let held = media.storePathsForId(suspended).complete
    media.encryptionKeyProvider = { fileGapPreviousKey }
    media.storeCachedResourceRepresentation("thumb", representationId: "small", keepDuration: .general, data: bytes("10aa"))
    media.dataQueue.sync {}
    media.encryptWrites = false
    media.storeResourceData(stale, range: 0..<2, data: bytes("1122"))
    media.storeResourceData(suspended, data: bytes("eeff"), synchronous: true)
    let leases = [media.keepResource(id: stale).start(), media.keepResource(id: thumb).start()]
    media.suspendResourceStorage([suspended])
    media.dataQueue.sync {}
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -8 * 86400)], ofItemAtPath: partial)
    media.encryptionKeyProvider = { fileGapKey }
    media.encryptWrites = true
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
    let deferred: [Any] = [fileGapMigration(media), fm.fileExists(atPath: partial), fm.fileExists(atPath: preview), fileGapFormat(held, media: media)]
    leases.forEach { $0.dispose() }
    media.resumeResourceStorage(suspended)
    media.dataQueue.sync {}
    let released: [Any] = [fileGapMigration(media), fm.fileExists(atPath: partial), fm.fileExists(atPath: preview), fileGapFormat(held, media: media)]
    return [deferred, released]
}

private func fileGapStaging(root: String) -> [Any] {
    let fm = FileManager.default
    let media = fileGapMedia(root: root)
    defer { fileGapDrain(media) }
    let prefix = media.basePath + "/"
    for id in ["blocked", "removed", "commit", "linked"] {
        fileGapWrite(prefix + id, bytes("000102"))
    }
    try! fm.linkItem(atPath: prefix + "linked", toPath: prefix + "linked.jpg")
    try! fm.createDirectory(atPath: prefix + "blocked.mbcopy.mbtmp", withIntermediateDirectories: true)
    try! fm.createDirectory(atPath: prefix + "linked.jpg.mbcopy", withIntermediateDirectories: true)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
    let result = fileGapMigration(media, willCommit: { path in
        if path == prefix + "removed" {
            try! fm.removeItem(atPath: path)
        } else if path == prefix + "commit" {
            try! fm.removeItem(atPath: path + ".mbcopy")
        }
    })
    return [result, ["blocked", "removed", "commit", "linked", "linked.jpg"].map { fileGapFormat(prefix + $0, media: media) },
        ["blocked.mbcopy", "removed.mbcopy", "commit.mbcopy", "linked.mbcopy"].map { fm.fileExists(atPath: prefix + $0) }]
}

private func fileGapPartialFailures(root: String) -> [Any] {
    let fm = FileManager.default
    let media = fileGapMedia(root: root)
    defer { fileGapDrain(media) }
    let path = media.storePathsForId(MediaResourceId("partial")).partial
    let meta = path + ".meta"
    let cipher = MediaBoxFileCipher(key: fileGapKey)
    let payload = bytes("eebbaa11")
    fileGapWrite(path, payload)
    fileGapWrite(meta, Data())
    try! fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -2 * 3600)], ofItemAtPath: path)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
    let failed: [Any] = [fileGapMigration(media), fileGapFormat(path, media: media), fm.fileExists(atPath: path + ".mbcopy")]

    let manager = MediaBoxFileManager(queue: nil)
    let map = MediaBoxFileMap()
    map.fill(0..<4)
    map.serialize(manager: manager, to: meta)
    let repaired: [Any] = [fileGapMigration(media), fileGapFormat(path, media: media)]

    let missing = root + "/dangling"
    let blocked = root + "/blocked"
    let target = root + "/target"
    let source = root + "/source"
    try! fm.createSymbolicLink(atPath: missing, withDestinationPath: root + "/missing")
    try! fm.createDirectory(atPath: blocked, withIntermediateDirectories: true)
    fileGapWrite(blocked + "/sentinel", bytes("01"))
    fileGapWrite(source, payload)
    let errors = [MediaBox.encryptPartialFile(from: missing, metaPath: meta, to: target, cipher: cipher),
        MediaBox.encryptPartialFile(from: source, metaPath: meta, to: blocked, cipher: cipher),
        MediaBox.encryptPartialFile(from: blocked, metaPath: meta, to: target, cipher: cipher)]
    return [failed, repaired, errors, fileGapHex(fm.contents(atPath: blocked + "/sentinel"))]
}

private func fileGapBatches(root: String) -> [Any] {
    let fm = FileManager.default
    let scan = root + "/scan"
    try! fm.createDirectory(atPath: scan, withIntermediateDirectories: true)
    let path = scan + "/item"
    fileGapWrite(path, bytes("112233"))
    let outside = root + "/outside"
    try! fm.linkItem(atPath: path, toPath: outside)
    func stopped(batchSize: Int) -> [Any] {
        var batches: [[[Any]]] = []
        var unchanged = 0
        let scanResult = MediaBox.scanMigrationGroups(directory: scan, changedSince: nil, unchanged: &unchanged,
            environment: MediaBoxEncryptionMigrationEnvironment(), batchSize: batchSize) { batch in
            batches.append(batch.map { [$0.primaryName, $0.names, $0.size] as [Any] })
            return false
        }
        return [String(describing: scanResult), batches, unchanged]
    }
    let fullBatch = stopped(batchSize: 1)
    let tailBatch = stopped(batchSize: 2)
    try! fm.removeItem(atPath: outside)
    try! fm.linkItem(atPath: path, toPath: scan + "/item.jpg")
    try! fm.linkItem(atPath: path, toPath: scan + "/item.png")
    let groups = MediaBox.migrationGroups(directory: scan, batchSize: 1)
    return [fullBatch, tailBatch, groups.map { [$0.primaryName, $0.names, $0.size] as [Any] }]
}

func filegapsProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/file-gaps-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    switch op[1] as! String {
    case "copy-errors": return fileGapCopyErrors(root: root)
    case "read-edges": return fileGapReadEdges(root: root)
    case "markers": return fileGapMarkers(root: root)
    case "scan": return fileGapScan(root: root)
    case "busy": return fileGapBusy(root: root)
    case "staging": return fileGapStaging(root: root)
    case "partial-failures": return fileGapPartialFailures(root: root)
    case "batches": return fileGapBatches(root: root)
    default: fatalError("unknown file gaps operation")
    }
}
