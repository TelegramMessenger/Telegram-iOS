import XCTest
import TelegramCore
import TelegramUIPreferences
@testable import ChatInputDictation

final class ChatInputDictationLanguageUsageTests: XCTestCase {
    private func sending(_ languages: [String], from usage: DictationLanguageUsage = .default) -> DictationLanguageUsage {
        var usage = usage
        for language in languages {
            usage = ChatInputDictationLanguageUsage.recording(language, in: usage) ?? usage
        }
        return usage
    }

    func testNoFrequentLanguageBeforeEnoughSends() {
        XCTAssertNil(ChatInputDictationLanguageUsage.frequentLanguage(self.sending(["ru-RU", "ru-RU", "ru-RU", "ru-RU"])))
        XCTAssertEqual(ChatInputDictationLanguageUsage.frequentLanguage(self.sending(["ru-RU", "ru-RU", "ru-RU", "ru-RU", "ru-RU"])), "ru")
    }

    func testKeyboardsOfOneLanguageCountTogether() {
        let usage = self.sending(["ru-RU", "ru", "en-US", "ru_RU", "ru-RU"])
        XCTAssertEqual(usage.entries.map(\.language).sorted(), ["en", "ru"])
        XCTAssertEqual(ChatInputDictationLanguageUsage.frequentLanguage(usage), "ru")
    }

    func testEmojiKeyboardIsNotALanguage() {
        XCTAssertNil(ChatInputDictationLanguageUsage.recording("emoji", in: .default))
        XCTAssertNil(ChatInputDictationLanguageUsage.recording("", in: .default))
    }

    func testNoFrequentLanguageWithoutAClearMajority() {
        XCTAssertNil(ChatInputDictationLanguageUsage.frequentLanguage(self.sending(["ru-RU", "en-US", "ru-RU", "en-US", "ru-RU", "en-US"])))
    }

    func testAChangeOfHabitShowsWithinDays() {
        let years = self.sending(Array(repeating: "en-US", count: 2000))
        XCTAssertEqual(ChatInputDictationLanguageUsage.frequentLanguage(years), "en")
        let afterMove = self.sending(Array(repeating: "ru-RU", count: 40), from: years)
        XCTAssertEqual(ChatInputDictationLanguageUsage.frequentLanguage(afterMove), "ru")
    }

    func testTheLastDictationsLanguageLeadsThenTheFrequentOne() {
        let languages = ChatInputDictationLanguages.candidates(remembered: "en-US", frequent: "ru", currentKeyboard: "de-DE", appLanguage: "en", keyboards: ["ru-RU", "en-US", "de-DE"])
        XCTAssertEqual(languages.locales.map(\.identifier), ["en-US", "ru-RU", "de-DE"])
    }

    func testTheFrequentLanguageLeadsBeforeAnyDictation() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, frequent: "ru", currentKeyboard: "en-US", appLanguage: "en", keyboards: ["ru-RU", "en-US"])
        XCTAssertEqual(languages.locales.map(\.identifier), ["ru-RU", "en-US"])
    }

    func testASendKeepsTheLastDictationsLanguage() {
        let usage = DictationLanguageUsage(entries: [], count: 0, lastDictationLanguage: "en-US")
        XCTAssertEqual(ChatInputDictationLanguageUsage.recording("ru-RU", in: usage)?.lastDictationLanguage, "en-US")
    }

    // What is stored has to come back: the weights and the language outlive the app's run.
    func testItSurvivesStorage() {
        let usage = DictationLanguageUsage(entries: [DictationLanguageUsage.Entry(language: "ru", weight: 1.97), DictationLanguageUsage.Entry(language: "en", weight: 0.5)], count: 7, lastDictationLanguage: "ru-RU")
        XCTAssertEqual(SharedPreferencesEntry(usage)?.get(DictationLanguageUsage.self), usage)
        let withoutDictation = DictationLanguageUsage(entries: [], count: 0)
        XCTAssertEqual(SharedPreferencesEntry(withoutDictation)?.get(DictationLanguageUsage.self), withoutDictation)
    }
}
