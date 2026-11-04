import Foundation
import TelegramCore

public func groupCallLogsPath(account: Account) -> String {
    return account.basePath + "/group-calls"
}

// Every group call writes a log and, when it ends, its stats (`.log.json`) here; Storage Usage neither counts nor clears
// the folder, so allocating a call's log keeps only the newest files.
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

public func allocateCallLogPath(account: Account) -> String {
    return allocateGroupCallLogPath(basePath: groupCallLogsPath(account: account))
}

func allocateGroupCallLogPath(basePath path: String) -> String {
    cleanupGroupCallLogs(path: path)
    
    let name = "log-\(Date())".replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    
    return "\(path)/\(name).log"
}
