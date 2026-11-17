import XCTest
import UIKit
@testable import InstantPageUI

/// A formula's source comes from any sender. `instantPageMathAttachment` hands SwiftMath only sources within
/// the guard's limits; anything else is drawn as its plain source text, the path a parse error takes.
final class InstantPageMathSourceGuardTests: XCTestCase {
    private func longCluster(marks count: Int) -> String {
        return "a" + String(repeating: "\u{E01EF}", count: count)
    }

    func testOrdinaryFormulasPass() {
        let formulas = [
            "x^2",
            "\\frac{a}{b}",
            "\\hat{x} + \\vec{v} = e\u{301}",
            "\\text{caf\u{E9} \u{65E5}\u{672C}}",
            // A family emoji with skin tones: 7 scalars in one cluster.
            "\\text{\u{1F468}\u{1F3FB}\u{200D}\u{1F469}\u{1F3FC}\u{200D}\u{1F467}}",
            // Subdivision flag of England: 7 scalars.
            "\\text{\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}}",
            "\u{43F}\u{440}\u{438}",
        ]
        for formula in formulas {
            XCTAssertTrue(instantPageMathSourceIsAcceptable(formula), formula)
        }
    }

    func testTheReportedSourceIsRejected() {
        XCTAssertFalse(instantPageMathSourceIsAcceptable(self.longCluster(marks: 4679)))
        XCTAssertFalse(instantPageMathSourceIsAcceptable(self.longCluster(marks: 4678)))
        XCTAssertFalse(instantPageMathSourceIsAcceptable("x^2 + \\text{" + self.longCluster(marks: 4679) + "}"))
    }

    func testScalarsPerCharacterLimit() {
        let limit = instantPageMathMaxScalarsPerCharacter
        XCTAssertTrue(instantPageMathSourceIsAcceptable("x + " + self.longCluster(marks: limit - 1)))
        XCTAssertFalse(instantPageMathSourceIsAcceptable("x + " + self.longCluster(marks: limit)))
    }

    func testLengthLimit() {
        let limit = instantPageMathMaxSourceLength
        XCTAssertTrue(instantPageMathSourceIsAcceptable(String(repeating: "x", count: limit)))
        XCTAssertFalse(instantPageMathSourceIsAcceptable(String(repeating: "x", count: limit + 1)))
        // The length is UTF-16 code units, as message text is measured.
        XCTAssertFalse(instantPageMathSourceIsAcceptable(String(repeating: "\u{1D465}", count: limit / 2 + 1)))
    }

    /// The guard runs before SwiftMath (which, in a test process, could not even load its fonts), so a
    /// rejected source falls back to plain text through the nil result.
    func testRejectedSourceHasNoAttachment() {
        XCTAssertNil(instantPageMathAttachment(latex: self.longCluster(marks: 4679), fontSize: 17.0, textColor: .black, mode: .inline))
        XCTAssertNil(instantPageMathAttachment(latex: self.longCluster(marks: 4679), fontSize: 17.0, textColor: .black, mode: .block))
    }
}
