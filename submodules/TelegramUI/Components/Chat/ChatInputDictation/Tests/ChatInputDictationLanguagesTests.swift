import XCTest
@testable import ChatInputDictation

final class ChatInputDictationLanguagesTests: XCTestCase {
    private func identifiers(_ languages: ChatInputDictationLanguages) -> [String] {
        return languages.locales.map { $0.identifier }
    }

    func testKeyboardLeadsThenAppThenOtherKeyboards() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "en-US", appLanguage: "ru", keyboards: ["en-US", "ru-RU", "de-DE"])
        XCTAssertEqual(self.identifiers(languages), ["en-US", "ru-RU", "de-DE"])
    }

    func testRememberedLeads() {
        let languages = ChatInputDictationLanguages.candidates(remembered: "ru-RU", currentKeyboard: "en-US", appLanguage: "en", keyboards: ["en-US", "ru-RU"])
        XCTAssertEqual(self.identifiers(languages), ["ru-RU", "en-US"])
    }

    func testIdentifiedLanguageMatchesItsLocaleInAnyForm() {
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru_RU", "ru-RU"))
        XCTAssertTrue(ChatInputDictationLanguages.isSameLanguage("ru", "ru-RU"))
        XCTAssertFalse(ChatInputDictationLanguages.isSameLanguage("uk-UA", "ru-RU"))
    }

    func testEmojiAndDictationKeyboardsAreNotLanguages() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "emoji", appLanguage: "en", keyboards: ["emoji", "dictation"])
        XCTAssertEqual(self.identifiers(languages), ["en"])
    }

    func testAtMostFourAtOnce() {
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "en-US", appLanguage: "ru", keyboards: ["de-DE", "fr-FR", "es-ES", "it-IT"])
        XCTAssertEqual(languages.locales.count, ChatInputDictationLanguages.maximumCount)
    }

    func testOfferedInEnglishAndInTheLanguagesTheSystemTranscribes() {
        let transcribed = ["ru-RU", "pt_BR", "en-US"]
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "en", keyboards: [], transcribedLanguages: []))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "ru", keyboards: [], transcribedLanguages: transcribed))
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "pt-br", keyboards: [], transcribedLanguages: transcribed))
        XCTAssertFalse(ChatInputDictationLanguages.isOffered(appLanguage: "uz", keyboards: ["uz-UZ", "emoji"], transcribedLanguages: transcribed))
    }

    func testAnUzbekWithARussianKeyboardDictatesInRussian() {
        let transcribed = ["ru-RU", "en-US"]
        XCTAssertTrue(ChatInputDictationLanguages.isOffered(appLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed))
        let languages = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: "uz-UZ", appLanguage: "uz", keyboards: ["uz-UZ", "ru-RU"], transcribedLanguages: transcribed)
        XCTAssertEqual(languages.locales.map(\.identifier), ["ru-RU"])
    }

    func testNotReadyUntilEveryoneHeardTheDelayAndSomethingWasSaid() {
        let heard = ChatInputDictationLanguageEvidence(heardUntil: 2.1, confidenceTotal: 8.0, characterCount: 10)
        let behind = ChatInputDictationLanguageEvidence(heardUntil: 1.5, confidenceTotal: 8.0, characterCount: 10)
        let silent = ChatInputDictationLanguageEvidence(heardUntil: 2.5)
        XCTAssertFalse(ChatInputDictationLanguageRace.isReady([heard, behind], delay: 2.0))
        XCTAssertFalse(ChatInputDictationLanguageRace.isReady([silent, silent], delay: 2.0))
        XCTAssertTrue(ChatInputDictationLanguageRace.isReady([heard, silent], delay: 2.0))
    }

    func testTheClearlyMoreConfidentWins() {
        let english = ChatInputDictationLanguageEvidence(heardUntil: 2.0, confidenceTotal: 4.0, characterCount: 10)
        let russian = ChatInputDictationLanguageEvidence(heardUntil: 2.0, confidenceTotal: 9.0, characterCount: 10)
        XCTAssertEqual(ChatInputDictationLanguageRace.choose([english, russian], leader: 0), 1)
    }

    func testTheLeaderKeepsItsPlaceWithinTheMargin() {
        let leader = ChatInputDictationLanguageEvidence(heardUntil: 2.0, confidenceTotal: 8.0, characterCount: 10)
        let other = ChatInputDictationLanguageEvidence(heardUntil: 2.0, confidenceTotal: 8.4, characterCount: 10)
        XCTAssertEqual(ChatInputDictationLanguageRace.choose([leader, other], leader: 0), 0)
    }

    func testALeaderThatHeardNothingLosesToOneThatHeardWords() {
        let leader = ChatInputDictationLanguageEvidence(heardUntil: 2.0)
        let other = ChatInputDictationLanguageEvidence(heardUntil: 2.0, confidenceTotal: 3.0, characterCount: 10)
        XCTAssertEqual(ChatInputDictationLanguageRace.choose([leader, other], leader: 0), 1)
    }

    // The race seen on a device: the Russian recognizer had written a whole sentence, all volatile and so without a
    // confidence, and lost to English's 0.36 as if it had heard nothing.
    func testWordsWithoutConfidenceAreWaitedFor() {
        let english = ChatInputDictationLanguageEvidence(heardUntil: 4.1, confidenceTotal: 6.5, characterCount: 18)
        let russian = ChatInputDictationLanguageEvidence(heardUntil: 2.2, textCount: 31)
        XCTAssertTrue(russian.isAwaitingConfidence)
        XCTAssertFalse(ChatInputDictationLanguageRace.isReady([english, russian], delay: 2.0))
    }

    func testWordsWithoutConfidenceBeatALowConfidenceWhenTheChoiceCantWait() {
        let english = ChatInputDictationLanguageEvidence(heardUntil: 4.1, confidenceTotal: 6.5, characterCount: 18)
        let russian = ChatInputDictationLanguageEvidence(heardUntil: 2.2, textCount: 31)
        XCTAssertEqual(ChatInputDictationLanguageRace.choose([english, russian], leader: 0), 1)
        let confidentEnglish = ChatInputDictationLanguageEvidence(heardUntil: 4.1, confidenceTotal: 16.0, characterCount: 18)
        XCTAssertEqual(ChatInputDictationLanguageRace.choose([confidentEnglish, russian], leader: 0), 0)
    }

    func testAVolatileTailDoesntHideTheConfidenceAlreadyFinal() {
        let partly = ChatInputDictationLanguageEvidence(heardUntil: 3.0, confidenceTotal: 9.0, characterCount: 10, textCount: 25)
        XCTAssertFalse(partly.isAwaitingConfidence)
        XCTAssertEqual(partly.confidence, 0.9)
    }
}
