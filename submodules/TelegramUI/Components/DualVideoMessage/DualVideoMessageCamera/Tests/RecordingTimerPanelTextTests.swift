import XCTest
@testable import DualVideoMessageCamera

/// The recording timer's text changes 30 times a second during a take: it is put together from its numbers, not through
/// `String(format:)` (3.4 ms a second of the XS's main thread), and must read exactly as that format did.
@available(iOS 17.0, *)
final class RecordingTimerPanelTextTests: XCTestCase {
    private static func formatted(_ duration: Double) -> String {
        let totalCentiseconds = Int(duration * 100.0)
        return String(format: "%d:%02d,%02d", totalCentiseconds / 6000, (totalCentiseconds / 100) % 60, totalCentiseconds % 100)
    }

    func testTheTimersTextIsTheFormatsForEveryHundredthOfTheFirstTwoMinutes() {
        for centiseconds in 0 ..< 12_000 {
            let duration = Double(centiseconds) / 100.0
            XCTAssertEqual(RecordingTimerPanelView.text(forDuration: duration), Self.formatted(duration), "\(duration)")
        }
    }

    func testTheTimersTextIsTheFormatsBetweenHundredthsAndAtLongerTakes() {
        let durations: [Double] = [0.0, 0.004, 0.0099, 0.015, 0.999, 9.995, 59.999, 60.0, 60.004, 61.23, 599.99, 600.0, 3599.99, 3600.0, 6000.0, 1.0 / 30.0, 2.0 / 3.0]
        for duration in durations {
            XCTAssertEqual(RecordingTimerPanelView.text(forDuration: duration), Self.formatted(duration), "\(duration)")
        }
        var duration = 0.0
        while duration < 90.0 {
            XCTAssertEqual(RecordingTimerPanelView.text(forDuration: duration), Self.formatted(duration), "\(duration)")
            duration += 1.0 / 30.0
        }
    }

    func testANegativeDurationReadsAsTheFormatHasIt() {
        for duration in [-0.004, -0.5, -1.0, -61.25] {
            XCTAssertEqual(RecordingTimerPanelView.text(forDuration: duration), Self.formatted(duration), "\(duration)")
        }
    }
}
