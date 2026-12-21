import XCTest
import QuartzCore
@testable import DualVideoMessageCamera

/// The lock pill's chevron bobs 3 pt up from its place. An additive animation's values are offsets added to the
/// model value: a `byValue` alone starts from the property's current value, so the chevron was drawn a whole position
/// lower (measured on Simulator A: model y 20, presented 37.4), below the pill.
@available(iOS 17.0, *)
final class RecordingLockPanelChevronTests: XCTestCase {
    func testTheHintIsAnOffsetFromTheChevronsPlace() {
        let hint = RecordingLockPanelView.chevronHint()
        XCTAssertEqual(hint.keyPath, "position.y")
        XCTAssertTrue(hint.isAdditive)
        XCTAssertEqual((hint.fromValue as? NSNumber)?.doubleValue, 0.0)
        XCTAssertEqual((hint.toValue as? NSNumber)?.doubleValue, -3.0)
        XCTAssertNil(hint.byValue)
    }

    func testTheChevronShowsOnlyOnceTheCapsuleHasRoomForIt() {
        // None in the circle, nor while the pill is too short to hold it under the padlock (it would touch it).
        XCTAssertEqual(RecordingLockPanelView.chevronAlpha(lockProgress: 0.0), 0.0)
        let short = stride(from: 0.0, through: 1.0, by: 0.01).map { CGFloat($0) }.filter { RecordingLockPanelView.height(lockProgress: $0) < 64.0 }
        XCTAssertFalse(short.isEmpty)
        for progress in short {
            XCTAssertEqual(RecordingLockPanelView.chevronAlpha(lockProgress: progress), 0.0, "at \(progress)")
        }
        // In the capsule, on the way up.
        XCTAssertGreaterThan(RecordingLockPanelView.chevronAlpha(lockProgress: 0.35), 0.3)
    }
}
