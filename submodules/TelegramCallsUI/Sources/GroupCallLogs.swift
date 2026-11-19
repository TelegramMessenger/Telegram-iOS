import Foundation
import SwiftSignalKit
import TelegramCore

public func groupCallLogsPath(account: Account) -> String {
    return account.basePath + "/group-calls"
}

// Every group call writes a log and, when it ends, its stats (`.log.json`) here; Storage Usage neither counts nor clears
// the folder, so allocating a call's log keeps only the newest files (about the last 10 calls).
let groupCallLogsLimit = 20

func cleanupGroupCallLogs(path: String) {
    let fileManager = FileManager.default
    if !fileManager.fileExists(atPath: path, isDirectory: nil) {
        try? fileManager.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: nil)
    }
    
    var oldest: [(URL, Date)] = []
    var count = 0
    if let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants], errorHandler: nil) {
        for url in enumerator {
            if let url = url as? URL {
                if let date = (try? url.resourceValues(forKeys: Set([.contentModificationDateKey])))?.contentModificationDate {
                    oldest.append((url, date))
                    count += 1
                }
            }
        }
    }
    if count > groupCallLogsLimit {
        oldest.sort(by: { $0.1 > $1.1 })
        while oldest.count > groupCallLogsLimit {
            try? fileManager.removeItem(atPath: oldest[oldest.count - 1].0.path)
            oldest.removeLast()
        }
    }
}

// Also run once after launch, so a folder that grew before the limit existed is pruned without another call.
public func cleanupGroupCallLogs(account: Account) {
    let path = groupCallLogsPath(account: account)
    if FileManager.default.fileExists(atPath: path) {
        cleanupGroupCallLogs(path: path)
    }
}

public func allocateCallLogPath(account: Account) -> String {
    let path = groupCallLogsPath(account: account)
    
    let _ = try? FileManager.default.createDirectory(at: URL(fileURLWithPath: path), withIntermediateDirectories: true, attributes: nil)
    // Off the main queue: the first prune of a long-grown folder deletes its whole backlog. The new log is the newest
    // file, so it is never pruned.
    Queue.concurrentBackgroundQueue().async {
        cleanupGroupCallLogs(path: path)
    }
    
    return groupCallLogPath(basePath: path)
}

func groupCallLogPath(basePath path: String) -> String {
    let name = "log-\(Date())".replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    
    return "\(path)/\(name).log"
}
