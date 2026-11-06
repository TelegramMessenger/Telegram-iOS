import XCTest
import TelegramCore
@testable import TextFormat

/// `instantPageSyntaxHighlight(for:from:)`: the colours a page's code is laid out with, from the message's stored
/// highlight and the ones kept in memory for its drafts.
final class InstantPageSyntaxHighlightDraftTests: XCTestCase {
    private func spec(_ text: String, _ language: String = "python") -> CachedMessageSyntaxHighlight.Spec {
        return CachedMessageSyntaxHighlight.Spec(language: language, text: text)
    }

    private func highlight(_ color: Int32, _ range: Range<Int>) -> MessageSyntaxHighlight {
        return MessageSyntaxHighlight(entities: [MessageSyntaxHighlight.Entity(color: color, range: range)])
    }

    func testAnExactEntryIsUsedAndTheFirstCacheWins() {
        let code = self.spec("x = 1")
        let stored = CachedMessageSyntaxHighlight(values: [code: self.highlight(1, 0 ..< 1)])
        let inMemory = CachedMessageSyntaxHighlight(values: [code: self.highlight(2, 0 ..< 1)])

        let result = instantPageSyntaxHighlight(for: [code], from: [stored, inMemory])

        XCTAssertEqual(result?.values[code], self.highlight(1, 0 ..< 1))
    }

    /// The next draft of a streamed code block: its text starts with the last one's, whose colours carry over.
    func testAGrowingCodeBlockKeepsTheColoursOfTheLongestCodeItStartsWith() {
        let short = self.spec("def f")
        let longer = self.spec("def f(x):")
        let draft = self.spec("def f(x):\n    return x")
        let inMemory = CachedMessageSyntaxHighlight(values: [short: self.highlight(1, 0 ..< 3), longer: self.highlight(2, 0 ..< 9)])

        let result = instantPageSyntaxHighlight(for: [draft], from: [nil, inMemory])

        XCTAssertEqual(result?.values[draft], self.highlight(2, 0 ..< 9))
    }

    func testCodeInAnotherLanguageOrThatChangedGetsNoColours() {
        let draft = self.spec("def f(x):")
        let inMemory = CachedMessageSyntaxHighlight(values: [
            self.spec("def f", "ruby"): self.highlight(1, 0 ..< 3),
            self.spec("class A"): self.highlight(2, 0 ..< 5)
        ])

        XCTAssertNil(instantPageSyntaxHighlight(for: [draft], from: [nil, inMemory]))
        XCTAssertNil(instantPageSyntaxHighlight(for: [draft], from: [nil, nil]))
    }

    func testOnlyTheGivenSpecsAreInTheResult() {
        let code = self.spec("x = 1")
        let stored = CachedMessageSyntaxHighlight(values: [code: self.highlight(1, 0 ..< 1), self.spec("y = 2"): self.highlight(1, 0 ..< 1)])

        XCTAssertEqual(instantPageSyntaxHighlight(for: [code], from: [stored])?.values.count, 1)
    }
}
