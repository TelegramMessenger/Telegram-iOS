#if RUST_REFERENCE
import Foundation
import NetworkLogging
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore

private var linkedLogKept: [Logger] = []

private final class LinkedLogRecords {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: Any) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Any] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private func linkedLogText(_ value: Any) -> String {
    if let text = value as? String {
        return text
    }
    let spec = value as! [String: Any]
    return String(repeating: spec["repeat"] as! String, count: spec["count"] as! Int)
}

private func linkedLogFiles(_ path: String) -> [URL] {
    let keys: Set<URLResourceKey> = [.creationDateKey]
    let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: Array(keys), options: [])) ?? []
    return urls.sorted { lhs, rhs in
        let left = (try? lhs.resourceValues(forKeys: keys))?.creationDate ?? .distantPast
        let right = (try? rhs.resourceValues(forKeys: keys))?.creationDate ?? .distantPast
        return left < right
    }
}

private func linkedLogCaptured(_ body: () -> Void) -> String {
    let pipe = Pipe()
    fflush(stdout)
    let saved = dup(STDOUT_FILENO)
    dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
    body()
    fflush(stdout)
    dup2(saved, STDOUT_FILENO)
    close(saved)
    pipe.fileHandleForWriting.closeFile()
    return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

func observeLinkedNetLog(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let root = NSTemporaryDirectory() + "linked-net-log-\(UUID().uuidString)/"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: nil)
    defer { try? FileManager.default.removeItem(atPath: root) }

    var trace: [Any] = []
    var loggers: [String: Logger] = [:]
    let tapped = LinkedLogRecords()
    var evaluations = 0
    func evaluated(_ text: String) -> String {
        evaluations += 1
        return text
    }
    func logger(_ value: Any) -> Logger {
        let name = value as! String
        if let current = loggers[name] {
            return current
        }
        let result = Logger(rootPath: root, basePath: root + name)
        result.logToConsole = false
        loggers[name] = result
        linkedLogKept.append(result)
        return result
    }
    func first<T>(_ signal: Signal<T, NoError>) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var result: T?
        let disposable = signal.start(next: { value in
            result = value
        }, completed: {
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 20) == .success, let value = result else {
            throw CocoaError(.featureUnsupported)
        }
        return value
    }
    func named(_ rows: [(String, String)]) -> [Any] {
        return rows.map { row -> [String] in
            let url = URL(fileURLWithPath: row.1)
            return [row.0, url.deletingLastPathComponent().lastPathComponent, url.lastPathComponent]
        }
    }
    func run(_ a: [Any]) throws {
        switch a[0] as! String {
        case "flags":
            let target = logger(a[1])
            target.logToFile = a[2] as! Bool
            target.logToConsole = a[3] as! Bool
        case "toFile":
            logger(a[1]).logToFile = a[2] as! Bool
            trace.append(MTLogEnabled())
        case "toConsole":
            logger(a[1]).logToConsole = a[2] as! Bool
            trace.append(MTLogEnabled())
        case "log":
            logger(a[1]).log(a[2] as! String, evaluated(linkedLogText(a[3])))
        case "short":
            logger(a[1]).shortLog(a[2] as! String, linkedLogText(a[3]))
        case "sync":
            logger(a[1]).sync()
        case "tap":
            let target = logger(a[1])
            target.tapTags = Set(a[2] as! [String])
            target.tap = { tag, text in
                tapped.add([tag, text])
            }
        case "tapped":
            trace.append(tapped.all)
        case "evaluations":
            trace.append(evaluations)
        case "files":
            logger(a[1]).sync()
            trace.append(linkedLogFiles(root + (a[1] as! String)).map { $0.lastPathComponent })
        case "read":
            logger(a[1]).sync()
            let url = linkedLogFiles(root + (a[1] as! String))[a[2] as! Int]
            trace.append(Array(try Data(contentsOf: url)).map { Int($0) })
        case "size":
            logger(a[1]).sync()
            let url = linkedLogFiles(root + (a[1] as! String))[a[2] as! Int]
            trace.append(try Data(contentsOf: url).count)
        case "write":
            let directory = root + (a[1] as! String)
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
            let data: Data
            if let count = a[3] as? Int {
                data = Data(repeating: 0x61, count: count)
            } else {
                data = Data(a[3] as! [UInt8])
            }
            try data.write(to: URL(fileURLWithPath: directory + "/" + (a[2] as! String)))
            Thread.sleep(forTimeInterval: 0.01)
        case "pause":
            logger(a[1]).sync()
            Thread.sleep(forTimeInterval: 0.01)
        case "collect":
            trace.append(named(try first(logger(a[1]).collectLogs(prefix: a[2] as? String))))
        case "collectAt":
            trace.append(named(try first(logger(a[1]).collectLogs(basePath: root + (a[2] as! String)))))
        case "collectShortFiles":
            trace.append(named(try first(logger(a[1]).collectShortLogFiles())))
        case "collectShort":
            trace.append(try first(logger(a[1]).collectShortLog()).map { [$0.0, $0.1] as [Any] })
        case "shared":
            Logger.setSharedLogger(logger(a[1]))
        case "register":
            registerLoggingFunctions()
        case "wire":
            NetworkRegisterLoggingFunction()
        case "gzip":
            trace.append(MTGzip.decompress(Data(a[1] as! [UInt8])) == nil)
        case "postbox":
            postboxLog(a[1] as! String)
            postboxLogSync()
        case "api":
            telegramApiLog(a[1] as! String)
        case "printed":
            let step = a[1] as! [Any]
            var failure: Error?
            let output = linkedLogCaptured {
                do {
                    try run(step)
                } catch {
                    failure = error
                }
            }
            if let failure = failure {
                throw failure
            }
            trace.append(output)
        case "trace2":
            trace2(a[1] as! String)
        case "trace1":
            trace1(a[1] as! String, what: a[2] as! String)
            Thread.sleep(forTimeInterval: 0.3)
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    for a in input["actions"] as! [[Any]] {
        try run(a)
    }
    return trace
}
#endif
