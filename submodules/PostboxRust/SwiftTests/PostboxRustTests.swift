import XCTest
import Postbox

final class PostboxRustTests: XCTestCase {
    func testRustConformance() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let suite = Process()
        suite.currentDirectoryURL = root
        suite.executableURL = root.appendingPathComponent("run.sh")
        try suite.run()
        suite.waitUntilExit()
        XCTAssertEqual(suite.terminationStatus, 0, "Rust conformance failed for \(Postbox.self)")
    }
}
