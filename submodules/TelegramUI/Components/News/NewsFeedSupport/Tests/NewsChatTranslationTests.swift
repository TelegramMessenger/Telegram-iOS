import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// A post For you shows translated opens its channel in the same translation (2026-12-17).
final class NewsChatTranslationTests: XCTestCase {
    private let settings = NewsForYouTranslationSettings(target: "pt-BR", targetLanguage: "pt", excludedLanguages: ["pt"])

    // A translated row: its language and the feed's target as saved, so the chat shows the translation stored under it.
    func testATranslatedPostOpensInTheFeedsTarget() {
        let state = NewsPostTranslationState.translated(indices: [0], source: "ru", target: "pt")
        XCTAssertEqual(newsChatTranslation(state: state, pendingLanguage: nil, settings: self.settings), NewsChatTranslation(fromLang: "ru", toLang: "pt-BR"))
        // What it shows decides, not a message of it still on its way.
        XCTAssertEqual(newsChatTranslation(state: state, pendingLanguage: "uk", settings: self.settings), NewsChatTranslation(fromLang: "ru", toLang: "pt-BR"))
    }

    // A translation on its way: the chat translates the post itself, from the pending message's language.
    func testAPostWhoseTranslationIsOnItsWayOpensTranslated() {
        XCTAssertEqual(newsChatTranslation(state: nil, pendingLanguage: "uk", settings: self.settings), NewsChatTranslation(fromLang: "uk", toLang: "pt-BR"))
    }

    // Switched to its original, nothing to translate, or translation off: the chat opens as it would.
    func testAPostShownInItsOriginalOpensAsItWould() {
        XCTAssertNil(newsChatTranslation(state: .original, pendingLanguage: nil, settings: self.settings))
        XCTAssertNil(newsChatTranslation(state: nil, pendingLanguage: nil, settings: self.settings))
        XCTAssertNil(newsChatTranslation(state: .translated(indices: [0], source: "ru", target: "pt"), pendingLanguage: nil, settings: nil))
        XCTAssertNil(newsChatTranslation(state: nil, pendingLanguage: "uk", settings: nil))
    }

    // A chat translates only with Premium and with chat translation available.
    func testTheVisitTakesPremiumAndChatTranslation() {
        let translation = NewsChatTranslation(fromLang: "ru", toLang: "pt-BR")
        XCTAssertEqual(newsChatTranslationVisit(translation, isPremium: true, chatTranslationAvailable: true), translation)
        XCTAssertNil(newsChatTranslationVisit(translation, isPremium: false, chatTranslationAvailable: true))
        XCTAssertNil(newsChatTranslationVisit(translation, isPremium: true, chatTranslationAvailable: false))
        XCTAssertNil(newsChatTranslationVisit(nil, isPremium: true, chatTranslationAvailable: true))
    }
}
