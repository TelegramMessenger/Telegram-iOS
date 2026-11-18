import XCTest
import CoreText
@testable import SwiftMath
@testable import InstantPageUI

/// SwiftMath's parser recurses once per nesting level, and its typesetter and display tree follow the parsed structure,
/// so the parser refuses more than `MTMathListBuilder.maxNestingDepth` levels: a deeper formula needs more stack than
/// the thread laying a message out has, and is drawn as its source text instead.
final class InstantPageMathNestingTests: XCTestCase {
    private func nested(_ count: Int, open: String, inner: String = "x", close: String) -> String {
        return String(repeating: open, count: count) + inner + String(repeating: close, count: count)
    }

    private func braces(_ count: Int) -> String {
        return self.nested(count, open: "{", close: "}")
    }

    private func sqrts(_ count: Int) -> String {
        return self.nested(count, open: "\\sqrt ", close: "")
    }

    private func lefts(_ count: Int) -> String {
        return self.nested(count, open: "\\left(", close: "\\right)")
    }

    /// Each level is two parser levels: the argument, and the group in braces it reads.
    private func fracs(_ count: Int) -> String {
        return self.nested(count, open: "\\frac{", close: "}{2}")
    }

    /// Each level is two parser levels, as for `\frac`.
    private func superscripts(_ count: Int) -> String {
        return self.nested(count, open: "x^{", close: "}")
    }

    private func parse(_ latex: String) -> (list: MTMathList?, error: NSError?) {
        var error: NSError?
        let list = MTMathListBuilder.build(fromString: latex, error: &error)
        return (list, error)
    }

    private func assertAccepted(_ latex: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let (list, error) = self.parse(latex)
        XCTAssertNil(error, name, file: file, line: line)
        XCTAssertNotNil(list, name, file: file, line: line)
    }

    private func assertRejected(_ latex: String, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let (list, error) = self.parse(latex)
        XCTAssertNil(list, name, file: file, line: line)
        XCTAssertEqual(error?.code, MTParseErrors.nestingTooDeep.rawValue, name, file: file, line: line)
    }

    private let n = MTMathListBuilder.maxNestingDepth

    func testLimit() {
        XCTAssertEqual(self.n, 16)
    }

    func testBraces() {
        self.assertAccepted(self.braces(self.n), "deepest braces")
        self.assertRejected(self.braces(self.n + 1), "one brace deeper")
    }

    func testSqrt() {
        self.assertAccepted(self.sqrts(self.n), "deepest sqrt")
        self.assertRejected(self.sqrts(self.n + 1), "one sqrt deeper")
    }

    func testLeftRight() {
        self.assertAccepted(self.lefts(self.n), "deepest left/right")
        self.assertRejected(self.lefts(self.n + 1), "one left/right deeper")
    }

    func testFractions() {
        self.assertAccepted(self.fracs(self.n / 2), "deepest frac")
        self.assertRejected(self.fracs(self.n / 2 + 1), "one frac deeper")
    }

    func testSuperscripts() {
        self.assertAccepted(self.superscripts(self.n / 2), "deepest superscripts")
        self.assertRejected(self.superscripts(self.n / 2 + 1), "one superscript deeper")
    }

    func testOtherConstructsCountToo() {
        // Accents, environments and \over all recurse through the same parser entry point.
        self.assertRejected(self.nested(self.n + 1, open: "\\hat ", close: ""), "hat")
        self.assertRejected(self.nested(self.n + 1, open: "\\begin{matrix}", close: "\\end{matrix}"), "matrix")
        self.assertRejected(self.nested(self.n + 1, open: "{a \\over ", close: "}"), "over")
        self.assertRejected(self.nested(self.n + 1, open: "\\text{", close: "}"), "text")
    }

    /// Siblings do not add up: only the depth counts.
    func testDepthIsNotLength() {
        self.assertAccepted(String(repeating: "\\sqrt{" + self.braces(self.n - 4) + "}", count: 50), "50 sqrt of deep braces")
        self.assertAccepted(String(repeating: "\\frac{a}{b}+", count: 1000) + "x", "1000 fractions")
    }

    func testOrdinaryNestingStillParses() {
        self.assertAccepted("\\left( \\frac{\\sqrt{x^{2}+1}}{1 + \\frac{1}{1 + \\frac{1}{x}}} \\right)^{n}", "continued fraction")
    }
}

private final class StackProbeBody {
    let body: () -> Void

    init(_ body: @escaping () -> Void) {
        self.body = body
    }
}

/// Typesetting with the app's formula font. The deepest formulas the parser takes are rendered the way a message renders
/// them (`instantPageMathAttachment`), on the thread that asks: a GCD worker laying a message out has 512 KiB of stack,
/// part of it already used by the layout around the formula.
final class InstantPageMathTypesettingTests: XCTestCase {
    /// The most stack the deepest accepted formula may take (parsed, typeset and drawn), in a debug build: half of a GCD
    /// worker's 512 KiB, the other half left to the layout that calls it.
    private let stackBudget = 256 * 1024

    override func setUp() {
        super.setUp()
        XCTAssertTrue(instantPageMathInstallTestFont(), "latinmodern-math is not in the test bundle")
    }

    private func loadMathFont(size: CGFloat) -> MTFont? {
        return instantPageMathTestFont(size: size)
    }

    /// The deepest formula of each kind that parses.
    private var deepestFormulas: [(String, String)] {
        let n = MTMathListBuilder.maxNestingDepth
        func nested(_ count: Int, _ open: String, _ close: String) -> String {
            return String(repeating: open, count: count) + "x" + String(repeating: close, count: count)
        }
        return [
            ("braces", nested(n, "{", "}")),
            ("sqrt", nested(n, "\\sqrt ", "")),
            ("sqrt with degree", nested(n, "\\sqrt[3]", "")),
            ("left/right", nested(n, "\\left(", "\\right)")),
            ("frac", nested(n / 2, "\\frac{", "}{2}")),
            ("superscripts", nested(n / 2, "x^{", "}")),
            ("pmatrix", nested(n, "\\begin{pmatrix}", "\\end{pmatrix}")),
            ("hat", nested(n, "\\hat ", "")),
            ("overline", nested(n, "\\overline ", "")),
            ("mathbf", nested(n, "\\mathbf ", "")),
            // A colour's content is not drawn, so a formula of colours alone draws nothing: `y` beside it does.
            ("color", "y" + nested(n / 2, "\\color{red}{", "}")),
            // `\text` and `\over` in braces are two levels each, as `\frac`.
            ("text", nested(n / 2, "\\text{", "}")),
            ("over", nested(n / 2, "{a \\over ", "}")),
        ]
    }

    private func attachment(_ latex: String) -> InstantPageMathAttachment? {
        return instantPageMathAttachment(latex: latex, fontSize: 17.0, textColor: .black, mode: .block)
    }

    /// Runs `body` on a thread with a 512 KiB stack, as a GCD worker has.
    private func runOnSmallStack(_ body: @escaping () -> Void) {
        let done = self.expectation(description: "small stack")
        let thread = Thread {
            body()
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        self.wait(for: [done], timeout: 60.0)
    }

    /// The most stack `body` uses: it runs on a stack filled with a pattern, and whatever it overwrote is counted.
    private func stackHighWaterMark(_ body: @escaping () -> Void) -> Int {
        let size = 4 * 1024 * 1024
        let stack = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16 * 1024)
        defer {
            stack.deallocate()
        }
        memset(stack, 0xAB, size)
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        defer {
            pthread_attr_destroy(&attributes)
        }
        pthread_attr_setstack(&attributes, stack, size)
        var thread: pthread_t?
        let argument = Unmanaged.passRetained(StackProbeBody(body)).toOpaque()
        let status = pthread_create(&thread, &attributes, { argument in
            Unmanaged<StackProbeBody>.fromOpaque(argument).takeRetainedValue().body()
            return nil
        }, argument)
        XCTAssertEqual(status, 0)
        pthread_join(thread!, nil)
        let bytes = stack.assumingMemoryBound(to: UInt8.self)
        var untouched = 0
        while untouched < size && bytes[untouched] == 0xAB {
            untouched += 1
        }
        return size - untouched
    }

    private func text(of display: MTDisplay) -> String {
        if let line = display as? MTCTLineDisplay {
            return line.attributedString?.string ?? ""
        }
        if let list = display as? MTMathListDisplay {
            return list.subDisplays.map(self.text(of:)).joined()
        }
        if let accent = display as? MTAccentDisplay {
            return accent.accentee.map(self.text(of:)) ?? ""
        }
        return ""
    }

    /// `\left…\right` typeset its inner list twice, and typesetting changes the list in place, so the second pass
    /// fused ordinary atoms again: `(ab)` was drawn `(abb)`.
    func testLeftRightDrawsItsContentOnce() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        let cases: [(String, String)] = [
            ("\\left( ab \\right)", "\u{1D44E}\u{1D44F}"),
            ("\\left( \\left( ab \\right) + c \\right)", "\u{1D44E}\u{1D44F}+\u{1D450}"),
            ("\\begin{pmatrix} ab & c \\end{pmatrix}", "\u{1D44E}\u{1D44F}\u{1D450}"),
            ("\\left( \\text{ab} \\right)", "ab"),
        ]
        for (latex, expected) in cases {
            let display = MTTypesetter.createLineForMathList(MTMathListBuilder.build(fromString: latex), font: font, style: .display)
            XCTAssertEqual(display.map(self.text(of:)), expected, latex)
        }
    }

    /// An accent's scripts moved onto an accent inside it, whose content was then typeset a second time after the
    /// first pass had changed it in place: like `\left( ab \right)`, the letters were fused twice.
    func testAccentWithScriptsDrawsItsContentOnce() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        for latex in ["\\hat{\\hat{ab}}^2", "\\hat{\\hat{\\hat{ab}}}_1^2"] {
            let text = MTTypesetter.createLineForMathList(MTMathListBuilder.build(fromString: latex), font: font, style: .display).map(self.text(of:))
            XCTAssertEqual(text?.hasPrefix("\u{1D44E}\u{1D44F}"), true, latex)
            XCTAssertEqual(text?.contains("\u{1D44F}\u{1D44F}"), false, latex)
        }
    }

    /// Each nested `\left…\right` doubled the typesetting work, so the deepest took tens of seconds. A hang guard, not a
    /// benchmark: it is well under the bound in a debug build on a loaded machine.
    func testNestedLeftRightTypesetsInLinearTime() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        let n = MTMathListBuilder.maxNestingDepth
        let latex = String(repeating: "\\left(", count: n) + "x" + String(repeating: "\\right)", count: n)
        let start = CFAbsoluteTimeGetCurrent()
        XCTAssertNotNil(MTTypesetter.createLineForMathList(MTMathListBuilder.build(fromString: latex), font: font, style: .display))
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 5.0)
    }

    func testDeepestFormulasStayWithinTheStackBudget() {
        for (name, latex) in self.deepestFormulas {
            var rendered = false
            let used = self.stackHighWaterMark {
                rendered = self.attachment(latex) != nil
            }
            XCTAssertTrue(rendered, name)
            XCTAssertLessThan(used, self.stackBudget, name)
        }
    }

    func testDeepestFormulasRenderFromASmallStack() {
        for (name, latex) in self.deepestFormulas {
            var rendered = false
            self.runOnSmallStack {
                rendered = self.attachment(latex) != nil
            }
            XCTAssertTrue(rendered, name)
        }
    }

    /// Deeper formulas are refused by the parser, from any stack, before they recurse far: drawn as their source text.
    func testDeeperFormulasAreRefusedFromASmallStack() {
        let deeper = MTMathListBuilder.maxNestingDepth + 1
        let formulas = [
            String(repeating: "{", count: 8000) + "x" + String(repeating: "}", count: 8000),
            String(repeating: "\\sqrt ", count: 3000) + "x",
            String(repeating: "\\left(", count: deeper) + "x" + String(repeating: "\\right)", count: deeper),
        ]
        for latex in formulas {
            var rendered = true
            self.runOnSmallStack {
                rendered = self.attachment(latex) != nil
            }
            XCTAssertFalse(rendered)
        }
    }
}
