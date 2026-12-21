import XCTest
import ComponentFlow
import CoreList
@testable import FormScreen

/// When content applies at once and when it animates (ItemList's `animateChanges`), and how a ComponentFlow transition
/// reaches CoreList.
final class FormTransitionTests: XCTestCase {
    func test_theFirstContentAppliesAtOnce() {
        guard case .none = formContentTransition(isFirstContent: true, animateChanges: true, appearanceChanged: false).animation else {
            return XCTFail("the first content animated")
        }
    }

    func test_aLaterContentAnimatesOnAFourTenthsSpring() {
        guard case let .curve(duration, curve) = formContentTransition(isFirstContent: false, animateChanges: true, appearanceChanged: false).animation, case .spring = curve else {
            return XCTFail("a later content did not animate on a spring")
        }
        XCTAssertEqual(duration, 0.4)
    }

    func test_aContentThatAsksForNoAnimationAppliesAtOnce() {
        guard case .none = formContentTransition(isFirstContent: false, animateChanges: false, appearanceChanged: false).animation else {
            return XCTFail("a content that asked for no animation animated")
        }
    }

    func test_aThemeOrTextSizeChangeAppliesAtOnce() {
        guard case .none = formContentTransition(isFirstContent: false, animateChanges: true, appearanceChanged: true).animation else {
            return XCTFail("a theme or text size change animated")
        }
    }

    func test_aSpringKeepsItsCurveInTheList() {
        XCTAssertEqual(formListTransition(.spring(duration: 0.4)), CoreListTransition.spring(duration: 0.4))
    }

    func test_otherCurvesEaseInOutInTheList() {
        XCTAssertEqual(formListTransition(.easeInOut(duration: 0.3)), CoreListTransition.easeInOut(duration: 0.3))
        XCTAssertEqual(formListTransition(ComponentTransition(animation: .curve(duration: 0.2, curve: .linear))), CoreListTransition.easeInOut(duration: 0.2))
    }

    func test_noAnimationIsImmediateInTheList() {
        XCTAssertTrue(formListTransition(.immediate).isImmediate)
    }
}
