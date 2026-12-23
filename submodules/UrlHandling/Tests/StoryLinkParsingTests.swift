import XCTest
@testable import UrlHandling

// A story link names the story by id, or by "live" for the peer's current live stream (t.me/<name>/s/live, #277).
final class StoryLinkParsingTests: XCTestCase {
    private func story(_ parsed: ParsedInternalUrl?) -> (String, ParsedInternalPeerUrlParameter.Story)? {
        if case let .peer(.name(name), .story(story))? = parsed {
            return (name, story)
        }
        return nil
    }

    func testLiveStoryLink() {
        guard let (name, story) = self.story(parseInternalUrl(context: nil, query: "qvapay/s/live")), case .live = story else {
            return XCTFail("t.me/qvapay/s/live must parse as the peer's live story")
        }
        XCTAssertEqual(name, "qvapay")
    }

    func testLiveStoryFullLink() {
        guard let (name, story) = self.story(parseFullInternalUrl(context: nil, url: "https://t.me/qvapay/s/live")), case .live = story else {
            return XCTFail("https://t.me/qvapay/s/live must parse as the peer's live story")
        }
        XCTAssertEqual(name, "qvapay")
    }

    func testStoryIdLink() {
        guard let (name, story) = self.story(parseInternalUrl(context: nil, query: "qvapay/s/123")), case let .id(id) = story else {
            return XCTFail("t.me/qvapay/s/123 must parse as story 123")
        }
        XCTAssertEqual(name, "qvapay")
        XCTAssertEqual(id, 123)
    }

    func testNonNumericStoryIdIsRejected() {
        XCTAssertNil(parseInternalUrl(context: nil, query: "qvapay/s/abc"))
        XCTAssertNil(parseInternalUrl(context: nil, query: "qvapay/s/3000000000"))
    }

    func testStoryLinkWithoutIdIsNotAStory() {
        XCTAssertNil(self.story(parseInternalUrl(context: nil, query: "qvapay/s/")))
        XCTAssertNil(self.story(parseInternalUrl(context: nil, query: "qvapay/s")))
    }

    func testStoryQueryParameter() {
        guard let (name, story) = self.story(parseInternalUrl(context: nil, query: "qvapay?story=live")), case .live = story else {
            return XCTFail("t.me/qvapay?story=live must parse as the peer's live story")
        }
        XCTAssertEqual(name, "qvapay")
    }
}
