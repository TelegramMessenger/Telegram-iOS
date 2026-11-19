import XCTest
@testable import ProfileModel

final class ProfileLayoutGateTests: XCTestCase {
    func test_requestOutsideLayout_relaysOutNow() {
        let gate = ProfileLayoutGate()
        XCTAssertTrue(gate.shouldRelayOutNow())
    }

    func test_requestDuringLayout_isAbsorbedByTheLayoutInProgress() {
        // A callback fired from inside the page's own update (the tabs switching pane while laid out) must not start a
        // second update: ComponentHostView traps on re-entry.
        let gate = ProfileLayoutGate()
        var answers: [Bool] = []
        gate.layOut {
            answers.append(gate.shouldRelayOutNow())
        }
        XCTAssertEqual(answers, [false])
        XCTAssertTrue(gate.shouldRelayOutNow())
    }

    func test_nestedLayout_staysClosedUntilTheOuterEnds() {
        let gate = ProfileLayoutGate()
        var answers: [Bool] = []
        gate.layOut {
            gate.layOut {
                answers.append(gate.shouldRelayOutNow())
            }
            answers.append(gate.shouldRelayOutNow())
        }
        XCTAssertEqual(answers, [false, false])
        XCTAssertTrue(gate.shouldRelayOutNow())
    }

    func test_layOut_returnsTheBodysValue() {
        let gate = ProfileLayoutGate()
        XCTAssertEqual(gate.layOut { 42 }, 42)
    }
}
