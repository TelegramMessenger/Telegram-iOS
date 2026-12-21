import XCTest
import Metal
@testable import CallVideoFilter

final class CallVideoSuperResolutionReportTests: XCTestCase {
    func testReportNamesSupportAndFactors() throws {
        guard #available(macOS 26.0, *) else {
            throw XCTSkip("needs macOS 26")
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("no Metal device")
        }
        let report = CallVideoSuperResolutionReport.run(device: device)
        print(report)
        XCTAssertTrue(report.contains("isSupported"))
        if report.contains("isSupported: true") {
            XCTAssertTrue(report.contains("320x180: "))
            XCTAssertTrue(report.contains("frame median"))
        }
    }
}
