import XCTest
import CoreGraphics
@testable import SwiftMath
@testable import InstantPageUI

/// Random formulas, well-formed and mutated, parsed, typeset and drawn: none may trap. A seeded generator, so a failure
/// reproduces; `third-party/SwiftMath/VENDOR.md` change 10 was found this way.
final class InstantPageMathFuzzTests: XCTestCase {
    private struct Generator {
        var state: UInt64

        mutating func next() -> UInt64 {
            // SplitMix64.
            self.state &+= 0x9E3779B97F4A7C15
            var z = self.state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }

        mutating func int(_ range: ClosedRange<Int>) -> Int {
            return range.lowerBound + Int(self.next() % UInt64(range.count))
        }

        mutating func pick<T>(_ items: [T]) -> T {
            return items[self.int(0 ... items.count - 1)]
        }
    }

    private static let atoms = ["x", "2", "+", "=", "(", ")", "|", "\\alpha", "\\sum", "\\int", "\\lim", "\\infty", "\u{E9}", "\u{430}\u{301}", "\\{", "\\|", "{}", "\\,", "\\!", "\\quad", "\\displaystyle", "\\scriptstyle", "\\color{red}{x}", "\\textcolor{red}{}", "\\colorbox{red}{}", "'", "\\prime", "\\cdot", "\\ldots", "\\not=", "\\mathrm{d}", "\\text{ab}", "\\text{}", "\\operatorname{f}"]
    private static let environments = ["matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix", "Bmatrix", "smallmatrix", "cases", "aligned", "split", "gather", "displaylines", "eqnarray"]
    private static let mutations = ["\\\\", "&", "{", "}", "[", "]", "^", "_", "\\", "\\left(", "\\right)", "\\right.", "\\over", "\\sqrt", "\\hat", "\\begin{matrix}", "\\end{matrix}", "\\begin{pmatrix}", "\\end{pmatrix}", "\\end{cases}", "\\begin{aligned}", "\\limits", "\\frac", "\\text{", "$", "$$", "\\(", "\\)", "\\[", "\\]", "#", "%", "~", "'", "\\not", "\\color{", "\\big", "\\middle|", "\\substack{", "\\cr", "\\choose", "\\displaystyle", " ", "a", "\u{301}", "\u{E01EF}", "\u{200D}"]

    private func formula(_ g: inout Generator, depth: Int) -> String {
        if depth <= 0 || g.int(0 ... 9) < 3 {
            return g.pick(Self.atoms)
        }
        func sequence(_ g: inout Generator) -> String {
            return (0 ..< g.int(0 ... 3)).map { _ in self.formula(&g, depth: depth - 1) }.joined()
        }
        switch g.int(0 ... 22) {
        case 0: return "\\frac{\(sequence(&g))}{\(sequence(&g))}"
        case 1: return "\\sqrt{\(sequence(&g))}"
        case 2: return "\\sqrt[\(sequence(&g))]{\(sequence(&g))}"
        case 3: return "\\left(\(sequence(&g))\\right)"
        case 4: return "\\left.\(sequence(&g))\\right|"
        case 5: return g.pick(["\\hat", "\\widehat", "\\vec", "\\overrightarrow", "\\bar", "\\tilde", "\\dot", "\\overleftarrow", "\\widetilde"]) + "{\(sequence(&g))}"
        case 6: return "{\(sequence(&g))}^{\(sequence(&g))}"
        case 7: return "{\(sequence(&g))}_{\(sequence(&g))}^{\(sequence(&g))}"
        case 8: return self.formula(&g, depth: depth - 1) + "^" + self.formula(&g, depth: depth - 1)
        case 9:
            let environment = g.pick(Self.environments)
            let separator = g.pick(["&", "\\\\"])
            let cells = (0 ..< g.int(1 ... 5)).map { _ in sequence(&g) }.joined(separator: separator)
            return "\\begin{\(environment)}\(cells)\\end{\(environment)}"
        case 10: return "\\overline{\(sequence(&g))}"
        case 11: return "\\underline{\(sequence(&g))}"
        case 12: return "\\binom{\(sequence(&g))}{\(sequence(&g))}"
        case 13: return "{\(sequence(&g)) \\over \(sequence(&g))}"
        case 14: return "{\(sequence(&g)) \\choose \(sequence(&g))}"
        case 15: return "\\cfrac{\(sequence(&g))}{\(sequence(&g))}"
        case 16: return "\\substack{" + (0 ..< g.int(1 ... 3)).map { _ in sequence(&g) }.joined(separator: "\\\\") + "}"
        case 17: return g.pick(["\\sum", "\\int", "\\prod", "\\lim"]) + g.pick(["", "\\limits", "\\nolimits"]) + "_{\(sequence(&g))}^{\(sequence(&g))}"
        case 18: return g.pick(["\\mathbf", "\\mathbb", "\\mathcal", "\\mathrm", "\\mathfrak", "\\mathsf", "\\mathtt", "\\text", "\\boldsymbol"]) + "{\(sequence(&g))}"
        case 19: return "\\big(" + sequence(&g) + "\\Bigg]"
        case 20: return "\\color{blue}{\(sequence(&g))}"
        case 21: return "\\dfrac{\(sequence(&g))}{\(sequence(&g))}"
        default: return "\\pmod{\(sequence(&g))}"
        }
    }

    private func mutated(_ source: String, _ g: inout Generator) -> String {
        var scalars = Array(source.unicodeScalars)
        for _ in 0 ..< g.int(1 ... 2) {
            let index = g.int(0 ... scalars.count)
            if g.int(0 ... 9) < 7 {
                scalars.insert(contentsOf: g.pick(Self.mutations).unicodeScalars, at: index)
            } else if !scalars.isEmpty {
                scalars.removeSubrange(min(index, scalars.count - 1) ..< min(scalars.count, index + g.int(1 ... 4)))
            }
        }
        var result = String.UnicodeScalarView()
        result.append(contentsOf: scalars)
        return String(result)
    }

    func testRandomFormulasDoNotTrap() {
        guard let font = instantPageMathTestFont(size: 20.0) else {
            XCTFail("latinmodern-math is not in the test bundle")
            return
        }
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        var g = Generator(state: 263)
        var parsed = 0
        for index in 0 ..< 3000 {
            var latex = self.formula(&g, depth: g.int(1 ... 6))
            if index % 2 == 1 {
                latex = self.mutated(latex, &g)
            }
            let rendered: Bool = instantPageMathRunOnRenderStack {
                guard let list = MTMathListBuilder.build(fromString: latex) else {
                    return false
                }
                for style in [MTLineStyle.display, .text] {
                    if let display = MTTypesetter.createLineForMathList(list, font: font, style: style) {
                        display.textColor = .black
                        display.draw(context)
                    }
                }
                return true
            }
            if rendered {
                parsed += 1
            }
        }
        // Most of them are well-formed: the fuzz reaches the typesetter.
        XCTAssertGreaterThan(parsed, 1000)
    }
}
