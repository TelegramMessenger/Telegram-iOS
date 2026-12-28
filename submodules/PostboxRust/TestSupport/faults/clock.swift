import Darwin
import Foundation
import SwiftSignalKit
@testable import Postbox

private func clockFaultDirectory(_ path: String) {
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
}

private func clockFaultIdentity(_ path: String) -> [String] {
    var info = stat()
    precondition(lstat(path, &info) == 0)
    return [String(info.st_dev), String(info.st_ino)]
}

private func clockFaultText(_ path: String) -> Any {
    guard let contents = FileManager.default.contents(atPath: path) else {
        return NSNull()
    }
    return String(decoding: contents, as: UTF8.self)
}

private func clockFaultChangeTime(_ root: String, directoryExists: Bool, replacement: String?) -> [Any] {
    let probe = root + "/probe"
    let originalPath = root + "/original"
    let replacementPath = root + "/replacement"
    if directoryExists {
        clockFaultDirectory(probe)
    }
    if let replacement {
        try! Data(replacement.utf8).write(to: URL(fileURLWithPath: replacementPath))
    }

    var retries: [[[String]]] = []
    let result = MediaBox.renameUpdatesChangeTime(directory: probe, afterWait: { source in
        let before = clockFaultIdentity(source)
        precondition(rename(source, originalPath) == 0)
        let retrySource = replacement == nil ? originalPath : replacementPath
        precondition(link(retrySource, source) == 0)
        retries.append([before, clockFaultIdentity(originalPath), clockFaultIdentity(source)])
    })
    let listing = (try? FileManager.default.contentsOfDirectory(atPath: probe)).map { $0.sorted() as Any } ?? NSNull()
    return [result, retries, listing, clockFaultText(originalPath), clockFaultText(replacementPath)]
}

private func clockFaultScan(_ root: String, symbolicLink: Bool, threshold: Int32, fixtures: [[Any]]) -> [Any] {
    let scan = root + "/scan"
    let candidate = scan + "/candidate"
    let target = symbolicLink ? root + "/outside" : candidate
    clockFaultDirectory(scan)
    clockFaultDirectory(target)
    if symbolicLink {
        precondition(symlink(target, candidate) == 0)
    }
    let paths = fixtures.map { fixture -> String in
        let path = target + "/" + (fixture[0] as! String)
        let text = fixture[1] as! String
        let date = fixture[2] as! Int
        try! Data(text.utf8).write(to: URL(fileURLWithPath: path))
        var times = utimbuf(actime: date, modtime: date)
        precondition(utime(path, &times) == 0)
        return path
    }

    let queue = Queue(name: "clock-fault.scan")
    var reads: [Any] = []
    queue.sync {
        let database = TempScanDatabase(queue: queue, basePath: root + "/db")!
        defer { database.dispose() }
        var remaining = 100
        var seen = Set<FileIdentity>()
        var unlinks: [String] = []
        let result = scanFiles(at: scan, olderThan: threshold, includeSubdirectories: true, performSizeMapping: false,
            tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining,
            seenLinkedInodes: &seen, didUnlink: { unlinks.append(String($0.dropFirst(scan.count + 1))) })
        reads = [result.totalSize, result.unlinkedCount, unlinks.sorted(), paths.map(clockFaultText)]
    }
    return reads
}

private func clockFaultDirectorySize(_ root: String, contents: String?) -> [Any] {
    let path = root + "/dirstat"
    var allocatedBlocks: Any = NSNull()
    if let contents {
        clockFaultDirectory(path)
        let file = path + "/payload"
        try! Data(contents.utf8).write(to: URL(fileURLWithPath: file))
        var info = stat()
        precondition(stat(file, &info) == 0)
        allocatedBlocks = info.st_blocks
    }
    var flags: [Int32] = []
    let size = statForDirectory(path: path, observeFlags: { flags.append($0) })
    return [size, flags, allocatedBlocks]
}

func clockFault(_ op: [Any]) -> [Any] {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("postbox-clock-" + UUID().uuidString).path
    clockFaultDirectory(root)
    defer { try! FileManager.default.removeItem(atPath: root) }
    switch op[1] as! String {
    case "ctime":
        return clockFaultChangeTime(root, directoryExists: op[2] as! Bool, replacement: op[3] as? String)
    case "scan":
        return clockFaultScan(root, symbolicLink: op[2] as! Bool, threshold: Int32(op[3] as! Int), fixtures: op[4] as! [[Any]])
    case "dirstat":
        return clockFaultDirectorySize(root, contents: op[2] as? String)
    default:
        fatalError("Unknown clockFault operation")
    }
}
