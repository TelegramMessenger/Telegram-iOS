import Foundation
import XCTest
@testable import TelegramCallsUI

// Every group call writes a log and its stats (`log-<date>.log`, `.log.json`) into the account's `group-calls`
// folder, which Storage Usage neither counts nor clears: allocating a call's log prunes it to the newest files.
final class GroupCallLogsTests: XCTestCase {
    private var path: String!

    override func setUp() {
        super.setUp()
        self.path = NSTemporaryDirectory() + "GroupCallLogsTests-\(UInt64.random(in: 0 ... UInt64.max))/group-calls"
        try? FileManager.default.createDirectory(atPath: self.path, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: (self.path as NSString).deletingLastPathComponent)
        super.tearDown()
    }

    private func writeLogs(count: Int) {
        let now = Date()
        for i in 0 ..< count {
            let filePath = self.path + "/log-\(i).log"
            FileManager.default.createFile(atPath: filePath, contents: Data(count: 16))
            try? FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-Double(count - i) * 60.0)], ofItemAtPath: filePath)
        }
    }

    private func remainingNames() -> Set<String> {
        return Set((try? FileManager.default.contentsOfDirectory(atPath: self.path)) ?? [])
    }

    func testCleanupKeepsOnlyTheNewestLogs() {
        self.writeLogs(count: 50)

        cleanupGroupCallLogs(path: self.path)
        let logPath = groupCallLogPath(basePath: self.path)

        let remaining = self.remainingNames()
        XCTAssertEqual(remaining.count, groupCallLogsLimit)
        XCTAssertEqual(remaining, Set((50 - groupCallLogsLimit ..< 50).map { "log-\($0).log" }))
        XCTAssertTrue(logPath.hasPrefix(self.path + "/log-"))
        XCTAssertTrue(logPath.hasSuffix(".log"))
    }

    func testCleanupKeepsLogsUnderTheLimit() {
        self.writeLogs(count: 5)

        cleanupGroupCallLogs(path: self.path)

        XCTAssertEqual(self.remainingNames().count, 5)
    }
}
