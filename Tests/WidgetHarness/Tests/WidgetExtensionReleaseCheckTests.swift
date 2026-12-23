import Foundation
import XCTest
@testable import MessageWidget

/// M8: the runtime extension's release check over the harness's corpus (widget-sandbox's, without `attacks`) through the
/// real extension on the simulator. The simulator neither tags memory nor limits the extension's, so the tag-fault control
/// is the device's (`-widget-extension-release-check` in DEBUG builds of the app).
@available(iOS 26.0, *)
final class WidgetExtensionReleaseCheckTests: XCTestCase {
    func testTheCorpusRunsThroughTheExtension() throws {
        let root = try XCTUnwrap(Bundle.main.url(forResource: "WidgetCorpus", withExtension: "bundle").flatMap(Bundle.init(url:))?.resourceURL)
        let found = MessageWidgetExtensionReleaseCheck.documents(in: root)
        XCTAssertGreaterThan(found.documents.count, 250)
        var options = MessageWidgetExtensionReleaseCheck.Options()
        options.secondsPerDocument = 0.3
        var report: MessageWidgetExtensionReleaseCheck.Report?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            report = MessageWidgetExtensionReleaseCheck.run(documents: found.documents, unreadable: found.unreadable, channel: XPCWidgetExtensionChannel.shared, options: options)
            done.signal()
        }
        let deadline = Date(timeIntervalSinceNow: 800.0)
        while done.wait(timeout: .now()) == .timedOut && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        let result = try XCTUnwrap(report, "the check did not finish")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = String(decoding: try encoder.encode(result), as: UTF8.self)
        print("widget extension release check: \(json)")
        XCTAssertTrue(result.passed, json)
        XCTAssertEqual(result.documents, found.documents.count)
    }
}
