import XCTest
import ChatInputDictation

/// A language a model writes in several codes (tinyasr 6: Uzbek's scripts, Arabic's dialects): Speech to Text's variant
/// menu, its order and its names (the guide of 2026-11-24, §3.2; the user: "Follow the guide").
final class SpeechModelVariantsTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let mixed: (String) -> String = { "\($0) (Mixed)" }

    private let uzbek = ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]
    /// The server lists them in lower case (seen 2026-11-24).
    private let uzbekAsListed = ["uz-cyrl", "uz-latin-russian", "uz-latn"]
    private let arabic = ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ"]

    /// The default first (the language's own code, or its likely script by CLDR), then the codes the system names (each
    /// subtag a script or a region: Cyrillic, Egypt), then the rest, each group in the record's order. One code, or
    /// none: no menu.
    func testTheMenusOrder() {
        XCTAssertEqual(SpeechModelVariants.codes(of: "uz", in: self.uzbek), ["uz-Latn", "uz-Cyrl", "uz-Latin-Russian"])
        XCTAssertEqual(SpeechModelVariants.codes(of: "uz", in: self.uzbekAsListed), ["uz-latn", "uz-cyrl", "uz-latin-russian"])
        XCTAssertEqual(SpeechModelVariants.codes(of: "ar", in: self.arabic), ["ar", "ar-EG", "ar-IQ", "ar-Levantine", "ar-Gulf"])
        XCTAssertEqual(SpeechModelVariants.codes(of: "en", in: self.uzbek), [])
        XCTAssertEqual(SpeechModelVariants.codes(of: "ru", in: ["en", "ru", "uk"]), [])
    }

    /// The guide's names: our own string for a known subtag combination (Uzbek's Latin with Russian words: the user's
    /// "Mixed"); else the system's name when it knows every subtag (a script, a region); else the subtags as written.
    /// The language's own code is its plain name.
    func testTheNames() {
        func title(_ code: String, _ language: String) -> String {
            return SpeechModelVariants.title(of: code, languageTitle: language, locale: self.english, mixed: self.mixed)
        }
        XCTAssertEqual(title("uz-Latn", "Uzbek"), "Uzbek (Latin)")
        XCTAssertEqual(title("uz-cyrl", "Uzbek"), "Uzbek (Cyrillic)")
        XCTAssertEqual(title("uz-Latin-Russian", "Uzbek"), "Uzbek (Mixed)")
        XCTAssertEqual(title("uz-latin-russian", "Uzbek"), "Uzbek (Mixed)")
        XCTAssertEqual(title("ar", "Arabic"), "Arabic")
        XCTAssertEqual(title("ar-EG", "Arabic"), "Arabic (Egypt)")
        XCTAssertEqual(title("ar-IQ", "Arabic"), "Arabic (Iraq)")
        XCTAssertEqual(title("ar-Levantine", "Arabic"), "Arabic (Levantine)")
        XCTAssertEqual(title("ar-Gulf", "Arabic"), "Arabic (Gulf)")
    }

    /// The variant in use: the one picked, if the model has it (whatever its case), else the default. Its name is the
    /// row's ("Uzbek (Latin)").
    func testTheVariantInUse() {
        XCTAssertEqual(SpeechModelVariants.current(of: "uz", in: self.uzbekAsListed, picked: [:]), "uz-latn")
        XCTAssertEqual(SpeechModelVariants.current(of: "uz", in: self.uzbekAsListed, picked: ["uz": "uz-Cyrl"]), "uz-cyrl")
        XCTAssertEqual(SpeechModelVariants.current(of: "ar", in: self.arabic, picked: ["ar": "ar-SA"]), "ar")
        XCTAssertEqual(SpeechModelVariants.current(of: "ar", in: self.arabic, picked: ["ar": "ar-EG"]), "ar-EG")
        XCTAssertNil(SpeechModelVariants.current(of: "ru", in: ["en", "ru", "uk"], picked: [:]))
    }
}
