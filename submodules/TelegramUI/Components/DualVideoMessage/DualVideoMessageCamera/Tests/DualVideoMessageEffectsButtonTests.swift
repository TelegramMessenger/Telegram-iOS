import XCTest
@testable import DualVideoMessageCamera

final class DualVideoMessageEffectsButtonTests: XCTestCase {
    /// Off: on, with the bar of signs. On, the bar away: the bar again. On, the bar up: off.
    func testEffectsButton() {
        XCTAssertEqual(DualVideoMessageEffectsButtonAction.of(isOn: false, isBarShown: false), .turnOnAndShowSigns)
        XCTAssertEqual(DualVideoMessageEffectsButtonAction.of(isOn: true, isBarShown: false), .showSigns)
        XCTAssertEqual(DualVideoMessageEffectsButtonAction.of(isOn: true, isBarShown: true), .turnOff)
    }
}
