import XCTest
import TelegramUIPreferences
@testable import TranslateUI

final class TranslationTargetLanguageTests: XCTestCase {
    private func target(stored: String?, source: String, base: String = "en", ignored: [String] = [], system: [String] = ["en"], preferred: [String] = ["en-US"]) -> String {
        return translationTargetLanguage(storedLanguage: stored, sourceLanguage: source, baseLanguage: base, ignoredLanguages: ignored, systemLanguages: system, preferredLanguages: preferred)
    }

    func testTheLanguageLastPickedIsUsed() {
        XCTAssertEqual(self.target(stored: "ru", source: "uk"), "ru")
        XCTAssertEqual(self.target(stored: "pt-BR", source: "de"), "pt-BR")
    }

    func testWithNothingStoredTheAppLanguageIsUsed() {
        XCTAssertEqual(self.target(stored: nil, source: "uk"), "en")
        XCTAssertEqual(self.target(stored: nil, source: "uk", base: "de"), "de")
        XCTAssertEqual(self.target(stored: "", source: "uk", base: "de"), "de")
    }

    func testAnUnsupportedStoredLanguageIsIgnored() {
        XCTAssertEqual(self.target(stored: "xx", source: "uk"), "en")
        XCTAssertEqual(self.target(stored: "russian", source: "uk", base: "de"), "de")
    }

    func testAStoredLanguageTheTextIsAlreadyInIsIgnored() {
        XCTAssertEqual(self.target(stored: "ru", source: "ru"), "en")
        XCTAssertEqual(self.target(stored: "pt-BR", source: "pt", base: "de"), "de")
    }

    func testTheAppLanguageFallbackForATextAlreadyInIt() {
        // The default picks another language when the text is in the app's language, as it did before a language was stored.
        XCTAssertEqual(self.target(stored: nil, source: "de", base: "de"), "en")
        XCTAssertEqual(self.target(stored: nil, source: "en", base: "en", ignored: ["en", "fr"]), "fr")
        XCTAssertEqual(self.target(stored: nil, source: "en", base: "en", system: ["en", "ru"]), "ru")
        XCTAssertEqual(self.target(stored: nil, source: "en", base: "en", system: ["en"], preferred: ["en-US", "es-ES"]), "es-ES")
        XCTAssertEqual(self.target(stored: "en", source: "en", base: "en", ignored: ["en", "fr"]), "fr")
        XCTAssertEqual(self.target(stored: nil, source: "uk", base: "en-raw"), "en")
    }

    func testTranslationSettingsKeepTheTargetLanguage() throws {
        let settings = TranslationSettings.defaultSettings.withUpdatedTranslateToLanguage("ru")
        let decoded = try JSONDecoder().decode(TranslationSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.translateToLanguage, "ru")
        XCTAssertEqual(decoded, settings)
        XCTAssertNotEqual(decoded, TranslationSettings.defaultSettings)
    }

    func testTranslationSettingsWithoutATargetLanguageEncodeAsBefore() throws {
        let data = try JSONEncoder().encode(TranslationSettings.defaultSettings)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["showTranslate", "translateChats"])

        let stored = try JSONDecoder().decode(TranslationSettings.self, from: Data(#"{"showTranslate":true,"translateChats":false}"#.utf8))
        XCTAssertNil(stored.translateToLanguage)
        XCTAssertTrue(stored.showTranslate)
    }
}
