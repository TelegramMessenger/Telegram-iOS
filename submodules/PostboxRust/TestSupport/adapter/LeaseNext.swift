import Darwin
import Foundation
@testable import Postbox

func leasenextProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/leasenext"
    let source = root + "/source.bin"
    if op.count == 3, let mode = op[2] as? String, mode == "purge" || mode == "compete" {
        return interleavedLease(root, source, bytes(op[1] as! String), mode == "purge")
    }
    if op.count == 3 && op[2] as! String == "drop-owner" {
        let files = FileManager.default
        try! files.createDirectory(atPath: root, withIntermediateDirectories: true)
        try! bytes(op[1] as! String).write(to: URL(fileURLWithPath: source))
        var owner: MediaBoxPlaintextLeaseStore? = MediaBoxPlaintextLeaseStore(rootPath: root + "/leases")
        weak var observer = owner
        owner!.releaseGracePeriod = 0.1
        let first = owner!.lease(sourcePath: source, fileName: "first.bin")!
        let second = owner!.lease(sourcePath: source, fileName: "second.bin")!
        first.release()
        owner!.retain(second, for: 0.1)
        owner = nil
        Thread.sleep(forTimeInterval: 0.35)
        let retained = files.contents(atPath: second.path).map(hex)
        second.release()
        let paths = [first.path, second.path].map { $0.replacingOccurrences(of: root + "/", with: "", options: .anchored).components(separatedBy: "/") }
        return [observer == nil, paths, files.contents(atPath: first.path).map(hex) as Any,
            retained as Any, files.contents(atPath: second.path).map(hex) as Any, files.contents(atPath: source).map(hex) as Any]
    }
    let store = MediaBoxPlaintextLeaseStore(rootPath: root + "/leases")
    store.releaseGracePeriod = 0
    let files = FileManager.default
    try! files.createDirectory(atPath: store.processDirectory, withIntermediateDirectories: true)
    try! bytes(op[1] as! String).write(to: URL(fileURLWithPath: source))

    let blocked: Bool
    let remainingEntries: [String]?
    let activePaths: [String]
    do {
        guard chflags(store.processDirectory, UInt32(UF_IMMUTABLE)) == 0 else {
            fatalError("could not make the test lease directory immutable: \(errno)")
        }
        defer {
            guard chflags(store.processDirectory, 0) == 0 else {
                fatalError("could not restore the test lease directory: \(errno)")
            }
        }
        blocked = store.lease(sourcePath: source, fileName: "file.bin") == nil
        remainingEntries = try? files.contentsOfDirectory(atPath: store.processDirectory)
        activePaths = store.activeLeasePaths
    }

    let retry = store.lease(sourcePath: source, fileName: "file.bin")
    defer { retry?.release() }
    return [
        blocked,
        remainingEntries as Any,
        activePaths,
        files.contents(atPath: source).map(hex) as Any,
        retry.flatMap { files.contents(atPath: $0.path) }.map(hex) as Any,
        retry?.isDecryptedCopy as Any
    ]
}

private func interleavedLease(_ root: String, _ source: String, _ payload: Data, _ purge: Bool) -> [Any] {
    let files = FileManager.default
    try! files.createDirectory(atPath: root, withIntermediateDirectories: true)
    let encryption = MediaBoxEncryption()
    let key = MediaBoxEncryptionKey(id: 31, key: Data(repeating: 11, count: 32))
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    MediaBoxEncryptionRegistry.register(basePath: root, encryption: encryption)
    defer { withExtendedLifetime(encryption) {} }
    precondition(MediaBoxContent.write(payload, to: source))
    let store = MediaBoxPlaintextLeaseStore(rootPath: root + "/leases")
    store.releaseGracePeriod = 0
    var winner: MediaBoxPlaintextLease?
    var entered = false
    encryption.keyProvider = {
        if !entered {
            entered = true
            if purge {
                store.purgeAll()
            } else {
                winner = store.lease(sourcePath: source, fileName: "race.bin")
            }
        }
        return key
    }
    let outer = store.lease(sourcePath: source, fileName: "race.bin")
    func counts() -> [Int] {
        [store.activeLeasePaths.count, try! files.contentsOfDirectory(atPath: store.processDirectory).count]
    }
    var reads: [Any] = [entered, outer != nil, counts()]
    if let winner {
        reads.append(outer?.path == winner.path)
        reads.append(outer?.isDecryptedCopy as Any)
        outer?.release()
        reads.append(counts())
        reads.append(files.contents(atPath: winner.path).map(hex) as Any)
        winner.release()
        reads.append(counts())
    }
    let retry = store.lease(sourcePath: source, fileName: "after.bin")!
    reads.append(files.contents(atPath: retry.path).map(hex) as Any)
    retry.release()
    reads.append(counts())
    return reads
}
