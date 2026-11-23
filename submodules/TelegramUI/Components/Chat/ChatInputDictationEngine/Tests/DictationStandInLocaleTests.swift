import Foundation
import XCTest
import ChatInputDictationEngine

/// Item 7 (the user, 2026-11-18): a sure "pt" asked Apple's stand-in for `Locale("pt")`, which SpeechAnalyzer maps to
/// pt_PT, not installed, while the phone may have pt_BR's model. When the given locale isn't on the phone, any locale of
/// the same language that is: the candidate's region first, then the device's, then any.
final class DictationStandInLocaleTests: XCTestCase {
    private func choose(_ language: String, candidate: String?, deviceRegion: String?, _ available: [String]) -> DictationStandInLocale.Choice? {
        return DictationStandInLocale.choose(language: language, candidate: candidate.map { Locale(identifier: $0) }, deviceRegion: deviceRegion, available: available.map { Locale(identifier: $0) })
    }

    /// The Duo's case: "pt" with no region, a Brazilian phone with pt_BR installed.
    func testALanguageWithoutRegionTakesTheDevicesRegion() {
        let choice = self.choose("pt", candidate: "pt", deviceRegion: "BR", ["en_US", "pt_BR"])
        XCTAssertEqual(choice?.locale.identifier, "pt_BR")
        XCTAssertEqual(choice?.reason, .deviceRegion)
    }

    func testTheCandidatesRegionComesFirst() {
        let choice = self.choose("es", candidate: "es-MX", deviceRegion: "US", ["es_ES", "es_MX", "es_US"])
        XCTAssertEqual(choice?.locale.identifier, "es_MX")
        XCTAssertEqual(choice?.reason, .candidateRegion)
    }

    func testWithoutTheCandidatesRegionTheDevicesRegion() {
        let choice = self.choose("es", candidate: "es-MX", deviceRegion: "US", ["es_ES", "es_US"])
        XCTAssertEqual(choice?.locale.identifier, "es_US")
        XCTAssertEqual(choice?.reason, .deviceRegion)
    }

    /// Neither region: any of the language, the same one every time (by identifier).
    func testOtherwiseAnyOfTheLanguageInAStableOrder() {
        let choice = self.choose("en", candidate: "en-GB", deviceRegion: "DE", ["en_US", "de_DE", "en_AU"])
        XCTAssertEqual(choice?.locale.identifier, "en_AU")
        XCTAssertEqual(choice?.reason, .anyOfTheLanguage)
        let noCandidate = self.choose("pt", candidate: nil, deviceRegion: nil, ["pt_PT", "pt_BR"])
        XCTAssertEqual(noCandidate?.locale.identifier, "pt_BR")
        XCTAssertEqual(noCandidate?.reason, .anyOfTheLanguage)
    }

    /// Languages as tinylid labels them: Cantonese (zh-HK) is not Chinese, and identifiers match whatever their
    /// separator.
    func testLanguagesAreTinylidLabels() {
        XCTAssertEqual(self.choose("zh", candidate: "zh-CN", deviceRegion: "HK", ["zh_HK", "zh_TW"])?.locale.identifier, "zh_TW")
        XCTAssertEqual(self.choose("yue", candidate: nil, deviceRegion: nil, ["zh_CN", "zh_HK"])?.locale.identifier, "zh_HK")
        XCTAssertEqual(self.choose("ru", candidate: "ru_RU", deviceRegion: nil, ["ru-RU"])?.reason, .candidateRegion)
    }

    func testNoneOfTheLanguageIsNone() {
        XCTAssertNil(self.choose("pt", candidate: "pt-BR", deviceRegion: "BR", ["es_ES", "en_US"]))
        XCTAssertNil(self.choose("pt", candidate: "pt-BR", deviceRegion: "BR", []))
    }
}
