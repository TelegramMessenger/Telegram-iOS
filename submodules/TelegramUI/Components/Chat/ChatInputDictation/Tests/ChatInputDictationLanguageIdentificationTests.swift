import XCTest
@testable import ChatInputDictation

final class ChatInputDictationLanguageIdentificationTests: XCTestCase {
    func testTheClearLeaderAmongTheCandidatesIsChosen() {
        let scores = ["en": 0.1, "ru": 0.6, "bg": 0.25]
        XCTAssertEqual(ChatInputDictationLanguageIdentification.choose(languageScores: scores, candidates: ["en-US", "ru-RU"]), "ru-RU")
    }

    func testNoneWhenTheCandidatesAreClose() {
        let scores = ["en": 0.4, "ru": 0.5]
        XCTAssertNil(ChatInputDictationLanguageIdentification.choose(languageScores: scores, candidates: ["en-US", "ru-RU"]))
    }

    func testNorwegianIsLabelledNo() {
        let scores = ["no": 0.9, "en": 0.05]
        XCTAssertEqual(ChatInputDictationLanguageIdentification.choose(languageScores: scores, candidates: ["en-US", "nb-NO"]), "nb-NO")
    }

    func testNoSpeechIsNoCandidate() {
        let scores = ["nospeech": 0.9, "en": 0.08, "ru": 0.02]
        XCTAssertEqual(ChatInputDictationLanguageIdentification.choose(languageScores: scores, candidates: ["en-US", "ru-RU"]), "en-US")
    }

    func testASureLanguageWithoutARecognizerIsUnsupported() {
        let supported: Set<String> = ["en", "ru", "no"]
        XCTAssertEqual(ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: ["uz": 0.9, "ru": 0.05], supportedLanguages: supported), "uz")
    }

    func testAnUnsureOrSupportedLanguageIsNotUnsupported() {
        let supported: Set<String> = ["en", "ru", "no"]
        // As heard on a device: speech in English with an accent.
        XCTAssertNil(ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: ["uz": 0.295, "en": 0.077], supportedLanguages: supported))
        XCTAssertNil(ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: ["ru": 0.9], supportedLanguages: supported))
        XCTAssertNil(ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: ["nospeech": 0.99], supportedLanguages: supported))
        // The list isn't known.
        XCTAssertNil(ChatInputDictationLanguageIdentification.unsupportedLanguage(languageScores: ["uz": 0.9], supportedLanguages: []))
    }

    func testLocalesBecomeTheModelsLabels() {
        XCTAssertEqual(ChatInputDictationLanguageIdentification.modelLabel("nb-NO"), "no")
        XCTAssertEqual(ChatInputDictationLanguageIdentification.modelLabel("ru_RU"), "ru")
        XCTAssertEqual(ChatInputDictationLanguageIdentification.modelLabel("zh-Hans-CN"), "zh")
    }

    func testNoneWhenTheModelHeardNoneOfThem() {
        XCTAssertNil(ChatInputDictationLanguageIdentification.choose(languageScores: ["de": 0.9], candidates: ["en-US", "ru-RU"]))
    }
}
