import XCTest
import UIKit
import SwiftSignalKit
import TelegramCore
import libprisma
@testable import TextFormat

private let testFont = UIFont.systemFont(ofSize: 17.0)

/// U+1F600 then "x": the text of issue #260's message as it was decoded with its leading U+FEFF dropped, so a
/// code block the sender put at 1..<4 begins between the two halves of the emoji.
private let shiftedText = "\u{1F600}x"
private let reportedEntities = [MessageTextEntity(range: 1 ..< 4, type: .Pre(language: "swift"))]

/// Whether `string` can be converted to UTF-8: what an Objective-C++ consumer's `UTF8String` needs.
private func isWellFormed(_ string: String) -> Bool {
    return (string as NSString).utf8String != nil
}

/// A string holding a lone low surrogate, which Swift's own `String` can never contain but a bridged `NSString` can.
private let loneSurrogateText = NSString(characters: [0xDE00, 0x78], length: 2) as String

private func applyEntities(_ text: String, _ entities: [MessageTextEntity], cachedMessageSyntaxHighlight: CachedMessageSyntaxHighlight? = nil) -> NSAttributedString {
    return stringWithAppliedEntities(
        text,
        entities: entities,
        baseColor: .black,
        linkColor: .blue,
        codeBlockTitleColor: .black,
        codeBlockAccentColor: .black,
        codeBlockBackgroundColor: .white,
        baseFont: testFont,
        linkFont: testFont,
        boldFont: testFont,
        italicFont: testFont,
        boldItalicFont: testFont,
        fixedFont: testFont,
        blockQuoteFont: testFont,
        message: nil,
        cachedMessageSyntaxHighlight: cachedMessageSyntaxHighlight
    )
}

private func attributeRange(_ string: NSAttributedString, _ key: NSAttributedString.Key, at index: Int) -> NSRange? {
    var range = NSRange(location: 0, length: 0)
    guard string.attribute(key, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: string.length)) != nil else {
        return nil
    }
    return range
}

private func highlight(_ specs: [CachedMessageSyntaxHighlight.Spec]) -> CachedMessageSyntaxHighlight? {
    var result: CachedMessageSyntaxHighlight?
    let expectation = XCTestExpectation(description: "highlight")
    let disposable = asyncStanaloneSyntaxHighlight(current: nil, specs: specs).start(next: { value in
        result = value
        expectation.fulfill()
    })
    XCTWaiter().wait(for: [expectation], timeout: 10.0)
    disposable.dispose()
    return result
}

final class MidSurrogateEntityRangeTests: XCTestCase {
    // MARK: - Code-block extraction for syntax highlighting

    func testReportedCodeBlockIsWidenedToTheWholeEmoji() {
        let specs = extractMessageSyntaxHighlightSpecs(text: shiftedText, entities: reportedEntities)
        XCTAssertEqual(specs.map(\.text), ["\u{1F600}x"])
        XCTAssertTrue(specs.allSatisfy { isWellFormed($0.text) })
    }

    func testReportedMessageWithItsMarkKeptHighlightsTheEmojiAndX() {
        let specs = extractMessageSyntaxHighlightSpecs(text: "\u{FEFF}\u{1F600}x", entities: reportedEntities)
        XCTAssertEqual(specs, [CachedMessageSyntaxHighlight.Spec(language: "swift", text: "\u{1F600}x")])
    }

    func testControlMessageIsUnchanged() {
        let specs = extractMessageSyntaxHighlightSpecs(text: "y\u{1F600}x", entities: reportedEntities)
        XCTAssertEqual(specs, [CachedMessageSyntaxHighlight.Spec(language: "swift", text: "\u{1F600}x")])
    }

    func testCodeBlockEndingInsideAnEmojiIsWidened() {
        let specs = extractMessageSyntaxHighlightSpecs(text: "x\u{1F600}y", entities: [MessageTextEntity(range: 0 ..< 2, type: .Pre(language: "swift"))])
        XCTAssertEqual(specs.map(\.text), ["x\u{1F600}"])
    }

    func testCodeBlockStartingPastTheEndIsDropped() {
        XCTAssertEqual(extractMessageSyntaxHighlightSpecs(text: "ab", entities: [MessageTextEntity(range: 5 ..< 9, type: .Pre(language: "swift"))]), [])
        XCTAssertEqual(extractMessageSyntaxHighlightSpecs(text: "ab", entities: [MessageTextEntity(range: 2 ..< 4, type: .Pre(language: "swift"))]), [])
    }

    // MARK: - The highlighter

    func testHighlightingTheReportedMessageCompletes() {
        let specs = extractMessageSyntaxHighlightSpecs(text: shiftedText, entities: reportedEntities)
        let result = highlight(specs)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.values.count, specs.count)
    }

    func testHighlightingTextWithoutAUtf8FormYieldsNoColours() {
        let spec = CachedMessageSyntaxHighlight.Spec(language: "swift", text: loneSurrogateText)
        XCTAssertEqual(highlight([spec])?.values[spec]?.entities, [])
    }

    func testSyntaxerReturnsNilForCodeWithoutAUtf8Form() {
        let syntaxer = Syntaxer()
        XCTAssertNotNil(syntaxer, "precondition: the grammars load in the test bundle")
        let theme = SyntaxterTheme(dark: false, textColor: .black, textFont: testFont, italicFont: testFont, mediumFont: testFont)
        XCTAssertNil(syntaxer?.syntax(loneSurrogateText, language: "swift", theme: theme))
        XCTAssertNil(syntaxer?.syntax("let x = 1", language: loneSurrogateText, theme: theme))
        XCTAssertNotNil(syntaxer?.syntax("let x = 1", language: "swift", theme: theme), "control")
    }

    // MARK: - Applying entities to a message

    func testReportedMessageRendersItsCodeBlockOverTheWholeEmoji() {
        let specs = extractMessageSyntaxHighlightSpecs(text: shiftedText, entities: reportedEntities)
        let string = applyEntities(shiftedText, reportedEntities, cachedMessageSyntaxHighlight: highlight(specs))
        XCTAssertEqual(string.string, shiftedText)
        XCTAssertEqual(attributeRange(string, NSAttributedString.Key("Attribute__Blockquote"), at: 0), NSRange(location: 0, length: 3))
    }

    func testMidSurrogateRangesOfOtherEntitiesCoverWholeCharacters() {
        let text = "a\u{1F600}b\u{1F600}c"
        // 0 a, 1-2 emoji, 3 b, 4-5 emoji, 6 c
        let string = applyEntities(text, [
            MessageTextEntity(range: 2 ..< 3, type: .Spoiler),
            MessageTextEntity(range: 3 ..< 5, type: .Url),
            MessageTextEntity(range: 5 ..< 7, type: .Code)
        ])
        XCTAssertEqual(attributeRange(string, NSAttributedString.Key(TelegramTextAttributes.Spoiler), at: 1), NSRange(location: 1, length: 2))
        XCTAssertEqual(attributeRange(string, NSAttributedString.Key(TelegramTextAttributes.URL), at: 3), NSRange(location: 3, length: 3))
        let url = string.attribute(NSAttributedString.Key(TelegramTextAttributes.URL), at: 3, effectiveRange: nil) as? String
        XCTAssertEqual(url, "b\u{1F600}")
        let code = string.attribute(NSAttributedString.Key(TelegramTextAttributes.Code), at: 4, effectiveRange: nil) as? String
        XCTAssertEqual(code, "\u{1F600}c")
        XCTAssertTrue([url, code].allSatisfy { $0.map(isWellFormed) ?? false })
    }

    func testRangesOnWholeCharactersAreUnchanged() {
        let string = applyEntities("y\u{1F600}x", [MessageTextEntity(range: 1 ..< 3, type: .Spoiler)])
        XCTAssertEqual(attributeRange(string, NSAttributedString.Key(TelegramTextAttributes.Spoiler), at: 1), NSRange(location: 1, length: 2))
    }

    func testEntityEnclosingASubstitutedDateStillCoversWholeCharacters() {
        // A date replaced by longer text moves the end of an entity that encloses it, after that entity's range was
        // already checked: "DDD" + emoji + "x" with code over 0..<5 ends inside the emoji once "DDD" becomes "DDDD".
        let string = NSMutableAttributedString(string: "DDD\u{1F600}x")
        let entities = [
            MessageTextEntity(range: 0 ..< 5, type: .Code),
            MessageTextEntity(range: 0 ..< 3, type: .FormattedDate(format: .relative, date: 1767268800))
        ]
        let adjusted = adjustedEntityRangesApplyingSubstitutions(string, entities: entities, baseAttributes: [:], formattedDateReplacement: { _, _ in
            return "DDDD"
        })
        XCTAssertEqual(string.string, "DDDD\u{1F600}x")
        let range = adjusted[0].flatMap { entityRangeInSubstitutedString($0, in: string) }
        XCTAssertEqual(range, NSRange(location: 0, length: 6))
        XCTAssertTrue(range.map { isWellFormed(string.attributedSubstring(from: $0).string) } ?? false)
    }

    func testHashtagMentionPairStartingWithAnEmojiKeepsTheWholeEmoji() {
        // "#tag+" then a mention whose first unit (normally "@") is half of an emoji.
        let string = applyEntities("#tag+\u{1F600}name", [
            MessageTextEntity(range: 0 ..< 4, type: .Hashtag),
            MessageTextEntity(range: 5 ..< 11, type: .Mention)
        ])
        let hashtag = string.attribute(NSAttributedString.Key(TelegramTextAttributes.Hashtag), at: 0, effectiveRange: nil) as? TelegramHashtag
        XCTAssertNotNil(hashtag)
        XCTAssertTrue(hashtag?.peerName.map(isWellFormed) ?? false)
    }

    // MARK: - Loading a message into the input field

    func testInputStateConversionWidensMidSurrogateRanges() {
        let string = chatInputStateStringWithAppliedEntities(shiftedText, entities: [
            MessageTextEntity(range: 1 ..< 4, type: .Pre(language: "swift")),
            MessageTextEntity(range: 0 ..< 1, type: .Bold)
        ])
        XCTAssertEqual(attributeRange(string, ChatTextInputAttributes.block, at: 0), NSRange(location: 0, length: 3))
        XCTAssertEqual(attributeRange(string, ChatTextInputAttributes.bold, at: 0), NSRange(location: 0, length: 2))
    }
}
