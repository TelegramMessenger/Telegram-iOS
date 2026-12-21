import XCTest
@testable import NewsFeedSupport

/// Added's "↑ N new" pill and language packs that have its count string only as a plain string.
final class NewsPackCountFormatTests: XCTestCase {
    private let key = "News.NewPostsCount"

    func testAPlainTranslationIsUsed() {
        // The Russian pack as the server sent it on 2026-12-07.
        let russian = [self.key: "Новых: %@", "News.NewPostsPill": "Новые публикации"]
        let format = newsPackPlainCountFormat(key: self.key, packs: [russian])
        XCTAssertEqual(format, "Новых: %@")
        XCTAssertEqual(newsFormatCount("Новых: %@", count: "40"), "Новых: 40")
    }

    func testPluralFormsLeaveItToTheAccessor() {
        // Once the platform has the key's plural forms, the generated accessor reads them (any form, even `_any` alone).
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: [["\(self.key)_any": "Новых: %@"]]))
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: [[self.key: "Новых: %@", "\(self.key)_1": "%@ новый"]]))
    }

    func testPluralFormsInTheBaseLanguageLeaveItToTheAccessor() {
        // The accessor finds a form in the secondary (base) component too.
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: [[self.key: "Новых: %@"], ["\(self.key)_many": "%@ новых"]]))
    }

    func testThePrimaryPacksPlainTextComesFirst() {
        XCTAssertEqual(newsPackPlainCountFormat(key: self.key, packs: [[self.key: "Новых: %@"], [self.key: "%@ new"]]), "Новых: %@")
        XCTAssertEqual(newsPackPlainCountFormat(key: self.key, packs: [[:], [self.key: "%@ new"]]), "%@ new")
    }

    func testAPlainTextWithoutTheCountIsAnotherString() {
        // `Passport.Scans` in the same packs: an old header ("SCANS"), not the count string the app reads.
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: [[self.key: "НОВЫЕ"]]))
    }

    func testNoTextLeavesItToTheAccessor() {
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: [[:]]))
        XCTAssertNil(newsPackPlainCountFormat(key: self.key, packs: []))
    }

    func testPositionalArgument() {
        XCTAssertEqual(newsPackPlainCountFormat(key: self.key, packs: [[self.key: "%1$@ nuevas"]]), "%1$@ nuevas")
        XCTAssertEqual(newsFormatCount("%1$@ nuevas", count: "1 234"), "1 234 nuevas")
    }

    func testAPercentSignInTheTextIsKept() {
        XCTAssertEqual(newsFormatCount("+%@ (100%)", count: "3"), "+3 (100%)")
    }
}
