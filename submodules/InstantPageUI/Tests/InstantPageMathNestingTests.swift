import XCTest
import CoreText
@testable import SwiftMath
@testable import InstantPageUI

/// SwiftMath's parser recurses once per nesting level, and its typesetter and display tree follow the parsed structure,
/// so the parser refuses more than `MTMathListBuilder.maxNestingDepth` levels: a few hundred overflowed any thread's
/// stack.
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

    func testLimit() {
        XCTAssertEqual(MTMathListBuilder.maxNestingDepth, 64)
    }

    func testBraces() {
        self.assertAccepted(self.braces(64), "64 braces")
        self.assertRejected(self.braces(65), "65 braces")
    }

    func testSqrt() {
        self.assertAccepted(self.sqrts(64), "64 sqrt")
        self.assertRejected(self.sqrts(65), "65 sqrt")
    }

    func testLeftRight() {
        self.assertAccepted(self.lefts(64), "64 left/right")
        self.assertRejected(self.lefts(65), "65 left/right")
    }

    func testFractions() {
        self.assertAccepted(self.fracs(32), "32 frac")
        self.assertRejected(self.fracs(33), "33 frac")
    }

    func testSuperscripts() {
        self.assertAccepted(self.superscripts(32), "32 superscripts")
        self.assertRejected(self.superscripts(33), "33 superscripts")
    }

    func testOtherConstructsCountToo() {
        // Accents, environments and \over all recurse through the same parser entry point.
        self.assertRejected(self.nested(65, open: "\\hat ", close: ""), "65 hat")
        self.assertRejected(self.nested(65, open: "\\begin{matrix}", close: "\\end{matrix}"), "65 matrix")
        self.assertRejected(self.nested(65, open: "{a \\over ", close: "}"), "65 over")
        self.assertRejected(self.nested(65, open: "\\text{", close: "}"), "65 text")
    }

    /// Siblings do not add up: only the depth counts.
    func testDepthIsNotLength() {
        self.assertAccepted(String(repeating: "\\sqrt{" + self.braces(60) + "}", count: 50), "50 sqrt of 61 levels")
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

/// Typesetting with the app's formula font. The deepest formulas the parser takes are parsed, typeset and drawn on the
/// render thread's stack (`instantPageMathRunOnRenderStack`): on a 512 KiB stack, a GCD worker's, 200 nested braces
/// crashed before the parser had a limit, and 64 nested `\sqrt` still do in a debug build.
final class InstantPageMathTypesettingTests: XCTestCase {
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
            ("color", nested(n / 2, "\\color{red}{", "}")),
        ]
    }

    /// Parses, typesets and draws, as `MTMathRenderer.render` does with the app's font. Returns whether it parsed.
    private func render(_ latex: String, font: MTFont) -> Bool {
        guard let list = MTMathListBuilder.build(fromString: latex) else {
            return false
        }
        if let display = MTTypesetter.createLineForMathList(list, font: font, style: .display) {
            display.textColor = .black
            let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            display.draw(context)
        }
        return true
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
        let size = 2 * instantPageMathRenderStackSize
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

    /// Each nested `\left…\right` doubled the typesetting work: 18 levels took 39 s in a debug build.
    func testNestedLeftRightTypesetsInLinearTime() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        let n = MTMathListBuilder.maxNestingDepth
        let latex = String(repeating: "\\left(", count: n) + "x" + String(repeating: "\\right)", count: n)
        let start = CFAbsoluteTimeGetCurrent()
        let display = instantPageMathRunOnRenderStack {
            return MTTypesetter.createLineForMathList(MTMathListBuilder.build(fromString: latex), font: font, style: .display)
        }
        XCTAssertNotNil(display)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 2.0)
    }

    func testDeepestFormulasUseLessThanHalfTheRenderStack() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        for (name, latex) in self.deepestFormulas {
            var parsed = false
            let used = self.stackHighWaterMark {
                parsed = self.render(latex, font: font)
            }
            XCTAssertTrue(parsed, name)
            XCTAssertLessThan(used, instantPageMathRenderStackSize / 2, name)
        }
    }

    func testDeepestFormulasRenderFromASmallStack() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        for (name, latex) in self.deepestFormulas {
            var parsed = false
            self.runOnSmallStack {
                parsed = instantPageMathRunOnRenderStack {
                    return self.render(latex, font: font)
                }
            }
            XCTAssertTrue(parsed, name)
        }
    }

    func testDeeperFormulasAreRefusedFromASmallStack() {
        guard let font = self.loadMathFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        let formulas = [
            String(repeating: "{", count: 8000) + "x" + String(repeating: "}", count: 8000),
            String(repeating: "\\sqrt ", count: 3000) + "x",
        ]
        for latex in formulas {
            var parsed = true
            self.runOnSmallStack {
                parsed = instantPageMathRunOnRenderStack {
                    return self.render(latex, font: font)
                }
            }
            XCTAssertFalse(parsed)
        }
    }
}
