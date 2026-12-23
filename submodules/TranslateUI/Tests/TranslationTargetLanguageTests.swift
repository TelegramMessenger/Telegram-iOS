import XCTest
import TelegramCore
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
        let decoded = try XCTUnwrap(SharedPreferencesEntry(settings)?.get(TranslationSettings.self))
        XCTAssertEqual(decoded.translateToLanguage, "ru")
        XCTAssertEqual(decoded, settings)
        XCTAssertNotEqual(decoded, TranslationSettings.defaultSettings)
    }

    /// `TranslationSettings` as builds before `translateToLanguage` encoded it.
    private struct SettingsBeforeTargetLanguage: Codable {
        var showTranslate: Bool
        var translateChats: Bool
        var ignoredLanguages: [String]?
    }
    
    func testStoredSettingsHoldNoTargetLanguageUntilOneIsPicked() throws {
        // The entry also holds a hash of the encoded type's name, so its bytes are compared by the key alone.
        let key = Data("translateToLanguage".utf8)
        let settings = TranslationSettings.defaultSettings.withUpdatedShowTranslate(true).withUpdatedIgnoredLanguages(["de"])
        XCTAssertNil(try XCTUnwrap(SharedPreferencesEntry(settings)).data.range(of: key))
        XCTAssertNotNil(try XCTUnwrap(SharedPreferencesEntry(settings.withUpdatedTranslateToLanguage("ru"))).data.range(of: key))
    }
    
    func testSettingsStoredByOlderBuildsHaveNoTargetLanguage() throws {
        let older = SettingsBeforeTargetLanguage(showTranslate: true, translateChats: true, ignoredLanguages: ["de"])
        let read = try XCTUnwrap(SharedPreferencesEntry(older)?.get(TranslationSettings.self))
        XCTAssertNil(read.translateToLanguage)
        XCTAssertEqual(read, TranslationSettings.defaultSettings.withUpdatedShowTranslate(true).withUpdatedIgnoredLanguages(["de"]))
    }
    
    func testOlderBuildsReadStoredSettingsWithATargetLanguage() throws {
        let entry = try XCTUnwrap(SharedPreferencesEntry(TranslationSettings.defaultSettings.withUpdatedIgnoredLanguages(["de"]).withUpdatedTranslateToLanguage("ru")))
        XCTAssertEqual(entry.get(TranslationSettings.self)?.translateToLanguage, "ru")
        
        let older = try XCTUnwrap(entry.get(SettingsBeforeTargetLanguage.self))
        XCTAssertEqual(older.ignoredLanguages, ["de"])
        XCTAssertTrue(older.translateChats)
    }
}
