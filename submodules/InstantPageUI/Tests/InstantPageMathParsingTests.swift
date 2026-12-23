import XCTest
@testable import SwiftMath
@testable import InstantPageUI

/// SwiftMath reads a formula one Swift `Character` (grapheme cluster) at a time, and a cluster can
/// carry thousands of scalars. These tests pin that such input neither traps nor changes how
/// ordinary formulas parse.
final class InstantPageMathParsingTests: XCTestCase {
    /// One base letter followed by `count` variation selectors: a single grapheme cluster.
    private func longCluster(marks count: Int) -> String {
        return "a" + String(repeating: "\u{E01EF}", count: count)
    }

    private func dump(_ list: MTMathList?) -> String {
        guard let list = list else {
            return "nil"
        }
        return "[" + list.atoms.map(self.dump(atom:)).joined(separator: ",") + "]"
    }

    private func dump(atom: MTMathAtom) -> String {
        let nucleus = atom.nucleus.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " ")
        var result = "\(Swift.type(of: atom)):\(atom.type):\(atom.fontStyle):<\(nucleus)>"
        if let fraction = atom as? MTFraction {
            result += "{num=\(self.dump(fraction.numerator)) den=\(self.dump(fraction.denominator))}"
        }
        if let radical = atom as? MTRadical {
            result += "{rad=\(self.dump(radical.radicand)) deg=\(self.dump(radical.degree))}"
        }
        if let inner = atom as? MTInner {
            result += "{inner=\(self.dump(inner.innerList))}"
        }
        if let accent = atom as? MTAccent {
            result += "{accent=\(self.dump(accent.innerList))}"
        }
        if let table = atom as? MTMathTable {
            result += "{cells=" + table.cells.map { $0.map(self.dump).joined(separator: "&") }.joined(separator: "\\\\") + "}"
        }
        if let superScript = atom.superScript {
            result += "^\(self.dump(superScript))"
        }
        if let subScript = atom.subScript {
            result += "_\(self.dump(subScript))"
        }
        return result
    }

    private func parse(_ latex: String) -> (list: MTMathList?, error: NSError?) {
        var error: NSError?
        let list = MTMathListBuilder.build(fromString: latex, error: &error)
        return (list, error)
    }

    /// Dumps recorded on the unpatched SwiftMath: the patch must not change how any of these parse.
    private let baseline: [(String, String)] = [
        ("x^2", "[MTMathAtom:Variable:defaultStyle:<78>^[MTMathAtom:Number:defaultStyle:<32>]]"),
        ("\\frac{a}{b}", "[MTFraction:Fraction:defaultStyle:<>{num=[MTMathAtom:Variable:defaultStyle:<61>] den=[MTMathAtom:Variable:defaultStyle:<62>]}]"),
        ("\\sqrt[3]{x+1}", "[MTRadical:Radical:defaultStyle:<>{rad=[MTMathAtom:Variable:defaultStyle:<78>,MTMathAtom:Binary Operator:defaultStyle:<2b>,MTMathAtom:Number:defaultStyle:<31>] deg=[MTMathAtom:Number:defaultStyle:<33>]}]"),
        ("\\hat{x} + \\vec{v}", "[MTAccent:Accent:defaultStyle:<302>{accent=[MTMathAtom:Variable:defaultStyle:<78>]},MTMathAtom:Binary Operator:defaultStyle:<2b>,MTAccent:Accent:defaultStyle:<20d7>{accent=[MTMathAtom:Variable:defaultStyle:<76>]}]"),
        // Precomposed accented letters.
        ("\u{E9} + \u{F1}", "[MTAccent:Accent:defaultStyle:<301>{accent=[MTMathAtom:Variable:defaultStyle:<65>]},MTMathAtom:Binary Operator:defaultStyle:<2b>,MTAccent:Accent:defaultStyle:<303>{accent=[MTMathAtom:Variable:defaultStyle:<6e>]}]"),
        // A decomposed one is the same Character, so it parses the same.
        ("e\u{301}", "[MTAccent:Accent:defaultStyle:<301>{accent=[MTMathAtom:Variable:defaultStyle:<65>]}]"),
        // A letter with a combining mark SwiftMath has no accent for: skipped in math mode...
        ("a\u{20D7}", "[]"),
        // ...and kept whole in text mode, as is a ZWJ emoji sequence.
        ("\\text{a\u{20D7}}", "[MTMathAtom:Ordinary:roman:<61 20d7>]"),
        ("\\text{\u{65E5}\u{672C} \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}}", "[MTMathAtom:Ordinary:roman:<65e5>,MTMathAtom:Ordinary:roman:<672c>,MTMathAtom:Ordinary:roman:<20>,MTMathAtom:Ordinary:roman:<1f468 200d 1f469 200d 1f467>]"),
        ("\\text{caf\u{E9}}", "[MTMathAtom:Variable:roman:<63>,MTMathAtom:Variable:roman:<61>,MTMathAtom:Variable:roman:<66>,MTAccent:Accent:roman:<301>{accent=[MTMathAtom:Variable:roman:<65>]}]"),
        // Literal Greek letters are skipped; Cyrillic ones are ordinary atoms.
        ("\u{3B1}\u{3B2} + \u{3A9}", "[MTMathAtom:Binary Operator:defaultStyle:<2b>]"),
        ("\u{43F}\u{440}\u{438}", "[MTMathAtom:Ordinary:defaultStyle:<43f>,MTMathAtom:Ordinary:defaultStyle:<440>,MTMathAtom:Ordinary:defaultStyle:<438>]"),
        ("\\mathbf{A} \\mathbb{R} \\mathcal{L} \\mathrm{d}x", "[MTMathAtom:Variable:bold:<41>,MTMathAtom:Variable:blackboard:<52>,MTMathAtom:Variable:caligraphic:<4c>,MTMathAtom:Variable:roman:<64>,MTMathAtom:Variable:defaultStyle:<78>]"),
        ("x \\le y \\cdot z", "[MTMathAtom:Variable:defaultStyle:<78>,MTMathAtom:Relation:defaultStyle:<2264>,MTMathAtom:Variable:defaultStyle:<79>,MTMathAtom:Binary Operator:defaultStyle:<22c5>,MTMathAtom:Variable:defaultStyle:<7a>]"),
        // CR LF is one Character of two scalars, skipped as whitespace.
        ("a\r\nb", "[MTMathAtom:Variable:defaultStyle:<61>,MTMathAtom:Variable:defaultStyle:<62>]"),
        ("\\left( \\frac{1}{2} \\right)", "[MTInner:Inner:defaultStyle:<>{inner=[MTFraction:Fraction:defaultStyle:<>{num=[MTMathAtom:Number:defaultStyle:<31>] den=[MTMathAtom:Number:defaultStyle:<32>]}]}]"),
        ("\\begin{pmatrix} a & b \\\\ c & d \\end{pmatrix}", "[MTInner:Inner:defaultStyle:<>{inner=[MTMathTable:Table:defaultStyle:<>{cells=[MTMathStyle:Style:defaultStyle:<>,MTMathAtom:Variable:defaultStyle:<61>]&[MTMathStyle:Style:defaultStyle:<>,MTMathAtom:Variable:defaultStyle:<62>]\\\\[MTMathStyle:Style:defaultStyle:<>,MTMathAtom:Variable:defaultStyle:<63>]&[MTMathStyle:Style:defaultStyle:<>,MTMathAtom:Variable:defaultStyle:<64>]}]}]"),
        ("x_{i}^{2} = \\sum_{n=1}^{\\infty} \\alpha_n", "[MTMathAtom:Variable:defaultStyle:<78>^[MTMathAtom:Number:defaultStyle:<32>]_[MTMathAtom:Variable:defaultStyle:<69>],MTMathAtom:Relation:defaultStyle:<3d>,MTLargeOperator:Large Operator:defaultStyle:<2211>^[MTMathAtom:Ordinary:defaultStyle:<221e>]_[MTMathAtom:Variable:defaultStyle:<6e>,MTMathAtom:Relation:defaultStyle:<3d>,MTMathAtom:Number:defaultStyle:<31>],MTMathAtom:Variable:defaultStyle:<3b1>_[MTMathAtom:Variable:defaultStyle:<6e>]]"),
    ]

    func testOrdinaryFormulasParseAsBefore() {
        for (formula, expected) in self.baseline {
            let (list, error) = self.parse(formula)
            XCTAssertNil(error, formula)
            XCTAssertEqual(self.dump(list), expected, formula)
        }
    }

    func testControlClusterIsSkipped() {
        let (list, error) = self.parse(self.longCluster(marks: 4678))
        XCTAssertNil(error)
        XCTAssertEqual(self.dump(list), "[]")
    }

    /// The reported source: the cluster's scalar values sum past `UInt32.max`.
    func testOverflowingClusterIsSkippedLikeTheControl() {
        let (list, error) = self.parse(self.longCluster(marks: 4679))
        XCTAssertNil(error)
        XCTAssertEqual(self.dump(list), "[]")
    }

    func testOverflowingClusterAmongOrdinaryAtoms() {
        let (list, error) = self.parse("x^2 + " + self.longCluster(marks: 10000) + " = \\frac{1}{" + self.longCluster(marks: 10000) + "}")
        XCTAssertNil(error)
        XCTAssertEqual(self.dump(list), "[MTMathAtom:Variable:defaultStyle:<78>^[MTMathAtom:Number:defaultStyle:<32>],MTMathAtom:Binary Operator:defaultStyle:<2b>,MTMathAtom:Relation:defaultStyle:<3d>,MTFraction:Fraction:defaultStyle:<>{num=[MTMathAtom:Number:defaultStyle:<31>] den=[]}]")
    }

    func testOverflowingClusterIsKeptWholeInText() {
        let cluster = self.longCluster(marks: 4679)
        let (list, error) = self.parse("\\text{" + cluster + "}")
        XCTAssertNil(error)
        XCTAssertEqual(list?.atoms.count, 1)
        XCTAssertEqual(list?.atoms.first?.type, .ordinary)
        XCTAssertEqual(list?.atoms.first?.nucleus, cluster)
    }

    func testOverflowingClusterHasNoAtom() {
        XCTAssertNil(MTMathAtomFactory.atom(forCharacter: Character(self.longCluster(marks: 4679))))
    }

    func testUtf32CharOfSingleScalarCharacters() {
        XCTAssertEqual(Character("x").utf32Char, 0x78)
        XCTAssertEqual(Character("\u{3B1}").utf32Char, 0x3B1)
        XCTAssertEqual(Character("\u{1D465}").utf32Char, 0x1D465)
        XCTAssertTrue(Character("\u{3B1}").isLowerGreek)
        XCTAssertTrue(Character("\u{3A9}").isCapitalGreek)
    }

    func testMultiScalarCharactersAreNotSimpleCharacters() {
        for character in [Character("a\u{20D7}"), Character("\r\n"), Character(self.longCluster(marks: 4679))] {
            XCTAssertFalse(character.isLowerGreek)
            XCTAssertFalse(character.isCapitalGreek)
            XCTAssertFalse(character.isGreekSymbol)
        }
        // Old sum 0x61 + 0x350 = 0x3B1, the value of alpha.
        XCTAssertFalse(Character("a\u{350}").isLowerGreek)
    }

    func testChangeFontStylesSingleScalarCharacters() {
        XCTAssertEqual(changeFont("x", fontStyle: .defaultStyle), "\u{1D465}")
        XCTAssertEqual(changeFont("A1", fontStyle: .bold), "\u{1D400}\u{1D7CF}")
        XCTAssertEqual(changeFont("d", fontStyle: .roman), "d")
    }

    /// The parser never puts a multi-scalar character in a variable or number atom, the only ones restyled;
    /// should one get there, it is kept as it is instead of trapping.
    func testChangeFontKeepsMultiScalarCharacters() {
        let cluster = self.longCluster(marks: 4679)
        for style: MTFontStyle in [.defaultStyle, .roman, .bold, .italic, .boldItalic, .caligraphic, .typewriter, .sansSerif, .fraktur, .blackboard] {
            XCTAssertEqual(changeFont("A\u{E01EF}", fontStyle: style), "A\u{E01EF}")
            XCTAssertEqual(changeFont("x" + cluster, fontStyle: style), changeFont("x", fontStyle: style) + cluster)
        }
    }
}
