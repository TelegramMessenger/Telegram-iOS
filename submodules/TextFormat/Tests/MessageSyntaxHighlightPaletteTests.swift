import XCTest
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
@testable import TextFormat

/// The cache stores libprisma's LIGHT palette, made for dark text on a light page. These pin how those colours are
/// shown on the bubble a code block is drawn in.
final class MessageSyntaxHighlightPaletteTests: XCTestCase {
    /// The colours libprisma's light palette gives the token kinds, which is all a cached highlight can hold.
    private let storedColors: [UInt32] = [0x708090, 0x999999, 0x990055, 0x669900, 0x9AAE6C, 0x0077AA, 0xDD4A68]

    /// The default Night theme's outgoing bubble (the purple-to-blue gradient) under a code block's black fill: 20%,
    /// and 10% before #136.
    private let nightOutgoingBubble: [UIColor] = [UIColor(rgb: 0xa256bf), UIColor(rgb: 0x9047ff), UIColor(rgb: 0x0771ff)]
    private let darkBlockFill = UIColor(white: 0.0, alpha: 0.2)
    private let previousDarkBlockFill = UIColor(white: 0.0, alpha: 0.1)

    private func backgrounds(_ bubble: [UIColor], fill: UIColor?) -> [UIColor] {
        return messageSyntaxHighlightBackgrounds(bubbleColors: bubble, blockFillColor: fill)
    }

    private func minimumContrast(_ color: UIColor, _ backgrounds: [UIColor]) -> CGFloat {
        return backgrounds.map { messageSyntaxHighlightContrast(color, $0) }.min() ?? 0.0
    }

    func testContrastMatchesWcag() {
        XCTAssertEqual(messageSyntaxHighlightContrast(.white, .black), 21.0, accuracy: 0.01)
        XCTAssertEqual(messageSyntaxHighlightContrast(UIColor(rgb: 0x777777), .white), 4.48, accuracy: 0.01)
    }

    /// The report: on the Night outgoing gradient the stored colours are 1.0–2.3:1.
    func testStoredColorsAreUnreadableOnTheNightOutgoingBubble() {
        let backgrounds = self.backgrounds(nightOutgoingBubble, fill: previousDarkBlockFill)
        for stored in storedColors {
            XCTAssertLessThan(minimumContrast(UIColor(rgb: stored), backgrounds), 2.5, String(format: "%06x", stored))
        }
    }

    func testEveryTokenReadsOnTheNightOutgoingBubble() {
        let backgrounds = self.backgrounds(nightOutgoingBubble, fill: darkBlockFill)
        guard let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [nightOutgoingBubble], blockFillColor: darkBlockFill) else {
            return XCTFail("white text takes a palette")
        }
        for stored in storedColors {
            let color = palette.color(forStoredColor: Int32(bitPattern: stored))
            XCTAssertGreaterThanOrEqual(minimumContrast(color, backgrounds), 4.5, String(format: "%06x", stored))
        }
    }

    /// The token kinds stay apart: every two of them, and each from plain text, at least 24 apart in sRGB (0...255 per
    /// channel; the closest pair on this bubble, comment and punctuation, is ~35).
    func testTokenKindsStayDistinct() {
        guard let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [nightOutgoingBubble], blockFillColor: darkBlockFill) else {
            return XCTFail("white text takes a palette")
        }
        func distance(_ lhs: UInt32, _ rhs: UInt32) -> Double {
            let dr = Double(Int((lhs >> 16) & 0xff) - Int((rhs >> 16) & 0xff))
            let dg = Double(Int((lhs >> 8) & 0xff) - Int((rhs >> 8) & 0xff))
            let db = Double(Int(lhs & 0xff) - Int(rhs & 0xff))
            return (dr * dr + dg * dg + db * db).squareRoot()
        }
        let colors = storedColors.map { palette.color(forStoredColor: Int32(bitPattern: $0)).rgb } + [0xffffff]
        for i in 0 ..< colors.count {
            for j in i + 1 ..< colors.count {
                XCTAssertGreaterThanOrEqual(distance(colors[i], colors[j]), 24.0, String(format: "%06x / %06x", colors[i], colors[j]))
            }
        }
    }

    /// The Night incoming bubble is near-black, where libprisma's own dark palette already reads: it is used as is (the
    /// comment aside, a slate gray).
    func testDarkBubbleTakesLibprismasDarkPalette() {
        let bubble = [UIColor(rgb: 0x1D1D1D, alpha: 0.9)]
        let fill = UIColor(rgb: 0x3e88f7).withAlphaComponent(0.1)
        guard let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [bubble], blockFillColor: fill) else {
            return XCTFail("white text takes a palette")
        }
        let expected: [UInt32: UInt32] = [
            0x708090: 0x8e9db0, 0x999999: 0xcccccc, 0x990055: 0xf08d49, 0x669900: 0x7ec699,
            0x9AAE6C: 0x67cdcc, 0x0077AA: 0xcc99cd, 0xDD4A68: 0xf8c555
        ]
        for (stored, dark) in expected {
            XCTAssertEqual(palette.color(forStoredColor: Int32(bitPattern: stored)).rgb, dark, String(format: "%06x", stored))
        }
    }

    /// Dark text sits on a light bubble, the page the stored palette was made for: nothing changes.
    func testDarkTextKeepsTheStoredColors() {
        XCTAssertNil(MessageSyntaxHighlightPalette(textColor: .black, bubbleFills: [[UIColor(rgb: 0xe1ffc7)]], blockFillColor: nil))
        XCTAssertNil(MessageSyntaxHighlightPalette(textColor: .black, bubbleFills: [[UIColor(rgb: 0xffffff)]], blockFillColor: nil))
    }

    /// The Day theme's blue outgoing bubble: white text reads at 2.2:1 there, which leaves no room for a palette. The
    /// stored colours are kept rather than turned into pastels as faint as the text.
    func testDayOutgoingBubbleKeepsTheStoredColors() {
        let bubble = [UIColor(rgb: 0x57b2e0), UIColor(rgb: 0x0088ff)]
        let fill = UIColor(white: 1.0, alpha: 0.1)
        XCTAssertLessThan(minimumContrast(.white, self.backgrounds(bubble, fill: fill)) * MessageSyntaxHighlightPalette.textContrastFraction, MessageSyntaxHighlightPalette.minimumTarget, "precondition")
        XCTAssertNil(MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [bubble], blockFillColor: fill))
    }

    /// Where white text itself reads below 4.5:1 but above the floor (a darker blue bubble), tokens keep close to the
    /// text's contrast instead of all turning white.
    func testLowContrastBubbleKeepsTokensNearTheText() {
        let bubble = [UIColor(rgb: 0x2f6fd0)]
        let fill = UIColor(white: 1.0, alpha: 0.1)
        let backgrounds = self.backgrounds(bubble, fill: fill)
        let textContrast = minimumContrast(.white, backgrounds)
        XCTAssertLessThan(textContrast, MessageSyntaxHighlightPalette.minimumContrast, "precondition")
        XCTAssertGreaterThanOrEqual(textContrast * MessageSyntaxHighlightPalette.textContrastFraction, MessageSyntaxHighlightPalette.minimumTarget, "precondition")
        guard let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [bubble], blockFillColor: fill) else {
            return XCTFail("white text takes a palette")
        }
        for stored in storedColors {
            let color = palette.color(forStoredColor: Int32(bitPattern: stored))
            XCTAssertGreaterThanOrEqual(minimumContrast(color, backgrounds), textContrast * 0.8 - 0.01, String(format: "%06x", stored))
            XCTAssertNotEqual(color.rgb, 0xffffff)
        }
    }

    func testUnknownStoredColorPassesThrough() {
        let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [nightOutgoingBubble], blockFillColor: darkBlockFill)
        XCTAssertEqual(palette?.color(forStoredColor: Int32(bitPattern: 0x123456)).rgb, 0x123456)
    }

    /// End to end: the report's Python through the real engine, then through `stringWithAppliedEntities`.
    func testReportedPythonReadsInTheNightOutgoingBubble() {
        let code = """
        import json
        # Load the raw movie data
        movies = pd.read_csv("movies.csv")
        genres = set()
        for g_list in movies["genres"]:
            if isinstance(g_list, list) and len(g_list) > 0:
                genres.update(g_list)
        class Movie: pass
        """
        let spec = CachedMessageSyntaxHighlight.Spec(language: "python", text: code)
        var cache: CachedMessageSyntaxHighlight?
        let expectation = XCTestExpectation(description: "highlight")
        let disposable = asyncStanaloneSyntaxHighlight(current: nil, specs: [spec]).start(next: { value in
            cache = value
            expectation.fulfill()
        })
        wait(for: [expectation], timeout: 10.0)
        disposable.dispose()
        guard let cache, let entities = cache.values[spec]?.entities, !entities.isEmpty else {
            return XCTFail("precondition: libprisma highlights the code")
        }
        for entity in entities {
            XCTAssertTrue(storedColors.contains(UInt32(bitPattern: entity.color)), String(format: "unmapped %06x", UInt32(bitPattern: entity.color)))
        }

        let palette = MessageSyntaxHighlightPalette(textColor: .white, bubbleFills: [nightOutgoingBubble], blockFillColor: darkBlockFill)
        XCTAssertNotNil(palette)
        let font = UIFont.systemFont(ofSize: 17.0)
        let string = stringWithAppliedEntities(code, entities: [MessageTextEntity(range: 0 ..< (code as NSString).length, type: .Pre(language: "python"))], baseColor: .white, linkColor: .white, codeBlockTitleColor: .white, codeBlockAccentColor: .white, codeBlockBackgroundColor: .clear, codeBlockFillColor: darkBlockFill, baseFont: font, linkFont: font, boldFont: font, italicFont: font, boldItalicFont: font, fixedFont: font, blockQuoteFont: font, message: nil, cachedMessageSyntaxHighlight: cache, codeSyntaxPalette: palette)
        let backgrounds = self.backgrounds(nightOutgoingBubble, fill: darkBlockFill)
        var checked = 0
        string.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: string.length), using: { value, range, _ in
            guard let color = value as? UIColor else {
                return
            }
            checked += 1
            XCTAssertGreaterThanOrEqual(minimumContrast(color, backgrounds), 4.5, "\((string.string as NSString).substring(with: range))")
        })
        XCTAssertGreaterThan(checked, 1)
    }
}
