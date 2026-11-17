import XCTest
import UIKit
@testable import SwiftMath
@testable import InstantPageUI

/// Formulas rendered the way a message renders them, through `instantPageMathAttachment`, with the app's font.
final class InstantPageMathRenderingTests: XCTestCase {
    override func setUp() {
        super.setUp()
        XCTAssertTrue(instantPageMathInstallTestFont(), "latinmodern-math is not in the test bundle")
    }

    private func attachment(_ latex: String) -> InstantPageMathAttachment? {
        return instantPageMathAttachment(latex: latex, fontSize: 17.0, textColor: .black, mode: .block)
    }

    func testOrdinaryFormulasRender() {
        for latex in ["x^2", "\\frac{a}{b}", "\\sqrt[3]{x+1}", "\\left( ab \\right)", "\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}"] {
            guard let attachment = self.attachment(latex) else {
                XCTFail(latex)
                continue
            }
            XCTAssertGreaterThan(attachment.rendered.size.width, 1.0, latex)
            XCTAssertGreaterThan(attachment.rendered.size.height, 1.0, latex)
        }
    }

    /// A group whose atoms draw nothing (a style change, a colour, whose content the typesetter does not draw) typeset
    /// to nil, which radicals, `\left…\right`, over- and underlines force-unwrapped.
    func testGroupsThatDrawNothingRender() {
        let formulas = [
            "\\sqrt{\\displaystyle}",
            "\\sqrt{\\color{red}{x}}",
            "\\sqrt[\\displaystyle]{x}",
            "\\left(\\displaystyle\\right)",
            "\\left(\\color{red}{x}\\right)",
            "\\overline{\\color{red}x}",
            "\\underline{\\scriptstyle}",
            "\\hat{\\displaystyle}",
            "\\frac{\\displaystyle}{\\color{red}{y}}",
            "x^{\\displaystyle}_{\\textcolor{red}{y}}",
            "\\sum^{\\colorbox{red}{x}}",
            "\\begin{pmatrix} \\displaystyle & \\color{red}{x} \\end{pmatrix}",
        ]
        for latex in formulas {
            XCTAssertNotNil(self.attachment(latex), latex)
        }
    }

    /// A radical's degree was finalized again at every level, and finalizing copies the whole subtree: a chain of
    /// degrees cost the square of its depth in copies of its content.
    func testRadicalDegreeChainRendersInLinearTime() {
        let depth = MTMathListBuilder.maxNestingDepth
        let latex = String(repeating: "\\sqrt[", count: depth) + String(repeating: "x", count: 15000) + String(repeating: "]y", count: depth)
        let start = CFAbsoluteTimeGetCurrent()
        XCTAssertNotNil(self.attachment(latex))
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 2.0)
    }

    func testRendererRefusesImagesOverThePixelLimit() {
        XCTAssertNotNil(MTMathRenderer.render(latex: "x^2", fontSize: 17.0, textColor: .black))
        XCTAssertNil(MTMathRenderer.render(latex: "x^2", fontSize: 17.0, textColor: .black, maxPixelCount: 100.0))
    }

    /// Within the length limit, a formula can still be large enough for an image of hundreds of MB.
    func testOversizedFormulaHasNoAttachment() {
        let text = "\\text{" + String(repeating: "m", count: 16000) + "}"
        XCTAssertNil(instantPageMathAttachment(latex: text, fontSize: 60.0, textColor: .black, mode: .block))
        let rows = (0 ..< 10).map { _ in Array(repeating: "x^2", count: 10).joined(separator: " & ") }.joined(separator: " \\\\ ")
        XCTAssertNotNil(self.attachment("\\begin{pmatrix} " + rows + " \\end{pmatrix}"))
    }

    /// A hang guard, not a benchmark: each case took from 4.8 s to minutes before its fix, and 1.5 s at most after it,
    /// in a debug build.
    private func assertRendersQuickly(_ latex: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let start = CFAbsoluteTimeGetCurrent()
        _ = self.attachment(latex)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 4.0, name, file: file, line: line)
    }

    /// A delimiter's extenders were found by rebuilding the glyph list for every count: quadratic in its height.
    func testTallDelimitersRenderQuickly() {
        let rows = String(repeating: "\\\\", count: 8000)
        self.assertRendersQuickly("\\begin{pmatrix}" + rows + "\\end{pmatrix}", "8000-row pmatrix")
        self.assertRendersQuickly(String(repeating: "\\left(", count: 4) + "\\begin{pmatrix}" + String(repeating: "\\\\", count: 7900) + "\\end{pmatrix}" + String(repeating: "\\right)", count: 4), "nested parentheses around 7900 rows")
        self.assertRendersQuickly("\\sqrt{\\begin{matrix}" + String(repeating: "\\\\", count: 8000) + "\\end{matrix}}", "radical around 8000 rows")
    }

    /// An accent over one character with scripts typesets its content again, and typesetting changes the list in place.
    func testAccentChainRendersQuickly() {
        let latex = String(repeating: "\\hat", count: 62) + "{" + String(repeating: "a", count: 15500) + "}^2"
        self.assertRendersQuickly(latex, "62 hats around 15500 letters")
    }

    /// The longest `\text` measures every character on its own: linear, but the heaviest such formula.
    func testLongestTextRendersQuickly() {
        self.assertRendersQuickly("\\text{" + String(repeating: "m", count: 16000) + "}", "16000-character text")
    }
}
