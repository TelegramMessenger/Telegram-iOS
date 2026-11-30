import Foundation
import XCTest
import TelegramCore
@testable import NewsFeedSupport

final class NewsSearchSnippetTests: XCTestCase {
    // The chat list's rule (`ChatListItem`): a match in the first 24 characters keeps the text's start.
    func testAnEarlyMatchKeepsTheStart() {
        let text = "Bitcoin rallies past the old high"
        XCTAssertEqual(newsSearchSnippetStart(text, firstMatchOffset: 0), 0)
        XCTAssertEqual(newsSearchSnippetStart(text, firstMatchOffset: 24), 0)
    }

    // A later match: the text starts at the nearest word more than 12 characters before it.
    func testALateMatchStartsAWordOrTwoBeforeIt() {
        let text = "One two three four five six seven eight nine ten target word"
        let match = (text as NSString).range(of: "target").location
        let start = newsSearchSnippetStart(text, firstMatchOffset: match)
        XCTAssertEqual((text as NSString).substring(from: start), "eight nine ten target word")
    }

    // No word far enough before the match: from the start.
    func testALongFirstWordKeepsTheStart() {
        let text = String(repeating: "x", count: 40) + " target"
        let match = (text as NSString).range(of: "target").location
        XCTAssertEqual(newsSearchSnippetStart(text, firstMatchOffset: match), 0)
    }

    // The text from a start, its entities moved with it; one across the start is cut, a custom emoji or date dropped.
    func testTheSuffixMovesItsEntities() {
        let text = "aaaa bbbb cccc dddd"
        let result = newsPreviewTextSuffix(text, entities: [
            MessageTextEntity(range: 0 ..< 4, type: .Bold),
            MessageTextEntity(range: 3 ..< 9, type: .Italic),
            MessageTextEntity(range: 2 ..< 7, type: .CustomEmoji(stickerPack: nil, fileId: 1)),
            MessageTextEntity(range: 10 ..< 14, type: .Underline)
        ], from: 5)
        XCTAssertEqual(result.text, "bbbb cccc dddd")
        XCTAssertEqual(result.entities, [
            MessageTextEntity(range: 0 ..< 4, type: .Italic),
            MessageTextEntity(range: 5 ..< 9, type: .Underline)
        ])
    }

    // A start inside a composed character moves past it.
    func testTheSuffixDoesNotSplitACharacter() {
        let text = "a😀b"
        XCTAssertEqual(newsPreviewTextSuffix(text, entities: [], from: 2).text, "b")
        XCTAssertEqual(newsPreviewTextSuffix(text, entities: [], from: 0).text, text)
    }
}
