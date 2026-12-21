import XCTest
@testable import TranslateUI

final class TranslationLanguageDetectionTests: XCTestCase {
    private func availability(_ text: String, dontTranslate: Set<String>) -> (canTranslate: Bool, language: String?) {
        return translationAvailability(text: text, showTranslate: true, showTranslateIfTopical: false, translateButtonAvailable: true, dontTranslateLanguages: dontTranslate)
    }

    // Short Russian replies the recognizer takes for Bulgarian, Kazakh or Ukrainian (0.5-0.9 on its own).
    private let shortRussian = ["Да", "Ага", "Норм", "Привет", "Го", "Супер", "Канал", "Стрим", "Проект", "Завтра", "Мем", "Кек", "Ору", "Пон", "Ясно"]

    func testShortRussianIsNotOfferedToARussianReader() {
        for text in self.shortRussian {
            let result = self.availability(text, dontTranslate: ["ru", "en"])
            XCTAssertFalse(result.canTranslate, text)
            XCTAssertEqual(result.language, "ru", text)
        }
    }

    func testLinksDoNotMakeRussianLatin() {
        for text in ["https://t.me/durov/123 вот тут", "Смотри https://youtube.com/watch?v=abc", "Мем дня 😂😂 https://t.me/memes/555"] {
            let result = self.availability(text, dontTranslate: ["ru", "en"])
            XCTAssertFalse(result.canTranslate, text)
        }
    }

    func testSentencesInRelatedLanguagesAreStillOffered() {
        let sentences: [(String, String)] = [
            ("bg", "Здравей, как си? Утре ще вали дъжд"),
            ("kk", "Сәлем, қалайсың? Ертең кездесеміз ба?"),
            ("uk", "Привіт, як справи? Що ти робиш сьогодні?"),
            ("be", "Прывітанне, як справы? Дзякуй за дапамогу")
        ]
        for (language, text) in sentences {
            let result = self.availability(text, dontTranslate: ["ru", "en"])
            XCTAssertTrue(result.canTranslate, text)
            XCTAssertEqual(result.language, language, text)
        }
    }

    func testLettersRuleOutLanguagesThatCannotWriteThem() {
        let russian = ruledOutCyrillicLanguages(sample: "Это очень интересная новость про выборы")
        XCTAssertTrue(russian.isSuperset(of: ["uk", "bg", "be", "kk"]))
        XCTAssertFalse(russian.contains("ru"))
        // One quoted Russian word in a longer Ukrainian text does not rule Ukrainian out.
        let ukrainian = ruledOutCyrillicLanguages(sample: "Сьогодні ми говорили про те що буде далі і всі погодилися що треба чекати ще тиждень а він сказав вы")
        XCTAssertFalse(ukrainian.contains("uk"))
    }

    func testSampleLeavesOutWhatIsNotLanguage() {
        XCTAssertEqual(translationLanguageSample(text: "Привет 👋 @user смотри https://x.com/a?b=1 и t.me/chan/12, м'ята! 123"), "Привет смотри и м'ята")
    }

    func testSampleRemovesEntitiesByUTF16Ranges() {
        let text = "😀😀 Привет https://a.b"
        let link = (text as NSString).range(of: "https://a.b")
        XCTAssertEqual(translationLanguageSample(text: text, removing: [link.location ..< link.location + link.length]), "Привет")
    }

    func testChatOfShortRussianRepliesIsRussian() {
        let samples = self.shortRussian.map { translationLanguageHypotheses(text: $0) }
        XCTAssertEqual(aggregatedTranslationLanguage(samples, supported: Set(supportedTranslationLanguages), userLanguages: ["ru"]), "ru")
    }

    func testLongMessagesOutweighShortOnes() {
        let samples = (self.shortRussian + ["Сәлем, қалайсың? Ертең кездесеміз ба?", "Рахмет, бәрі жақсы, мен үйге келдім"]).map { translationLanguageHypotheses(text: $0) }
        XCTAssertEqual(aggregatedTranslationLanguage(samples, supported: Set(supportedTranslationLanguages), userLanguages: ["ru"]), "kk")
    }

    func testShortConfusionResolvesOnlyWithinAGroup() {
        XCTAssertEqual(translationLanguageResolvingShortConfusion("bg", userLanguages: ["ru", "en"]), "ru")
        XCTAssertEqual(translationLanguageResolvingShortConfusion("es", userLanguages: ["ru", "en"]), "es")
        XCTAssertEqual(translationLanguageResolvingShortConfusion("bg", userLanguages: ["en"]), "bg")
    }
}
