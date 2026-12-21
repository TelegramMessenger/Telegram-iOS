import Foundation
import XCTest
import ChatInputDictationEngine

final class EngineValuesTests: XCTestCase {
    private func w(_ text: String) -> TinyASRWord {
        return TinyASRWord(text: text, start: 0.0, end: 0.0)
    }

    /// The text only: the words' segments are `TranscriptSegmentsTests`'.
    private func text(_ transcript: DictationTranscript) -> DictationTranscript {
        return DictationTranscript(finalized: transcript.finalized, volatile: transcript.volatile)
    }

    func testParsesEveryEventType() {
        let json = #"[{"type":"commit","words":[{"text":"Hello,","start":0.52,"end":0.9}]},{"type":"partial","open":[{"text":"how","start":1.0,"end":1.2}],"tail":[{"text":"are","start":1.3,"end":1.4}]},{"type":"language","lang":"uk"},{"type":"eou","at":3.1,"p":0.93},{"type":"future"}]"#
        XCTAssertEqual(TinyASREvent.parse(json), [
            .commit([TinyASRWord(text: "Hello,", start: 0.52, end: 0.9)]),
            .partial(open: [TinyASRWord(text: "how", start: 1.0, end: 1.2)], tail: [TinyASRWord(text: "are", start: 1.3, end: 1.4)]),
            .language("uk"),
            .endOfTurn(at: 3.1, probability: 0.93)
        ])
        XCTAssertEqual(TinyASREvent.parse("not json"), [])
    }

    /// tinyasr 3's packs name their languages ("uz-Latn", "uz-Cyrl", "uz-Latin-Russian"): a language event says the
    /// dictation's label, "uz".
    func testALanguageEventSaysTheLabel() {
        XCTAssertEqual(TinyASREvent.parse(#"[{"type":"language","lang":"uz-Cyrl"}]"#), [.language("uz")])
        XCTAssertEqual(TinyASREvent.parse(#"[{"type":"language","lang":"uk"}]"#), [.language("uk")])
    }

    /// The guide's §3.2 (2026-11-24; the user: "Follow the guide"): the variant picked, if the pack has it; else the
    /// model's default, the language's own code ("ar") or the one in its likely script by CLDR with nothing more
    /// ("uz-Latn"; Serbian is Cyrillic); else the pack's first code for it. No keyboard counts any more.
    func testAVariantIsThePickElseTheModelsDefault() {
        let arabic = ["ar", "ar-EG", "ar-Levantine", "ar-Gulf"]
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "ar", in: arabic, preferred: [:]), "ar")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "ar", in: arabic, preferred: ["ar": "ar-EG"]), "ar-EG")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "ar", in: arabic, preferred: ["ar": "ar-levantine"]), "ar-Levantine")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "ar", in: arabic, preferred: ["ar": "ar-SA"]), "ar")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "sr", in: ["sr-Latn", "sr-Cyrl"], preferred: [:]), "sr-Cyrl")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: ["uz-Latin-Russian", "uz-Cyrl", "uz-Latn"], preferred: [:]), "uz-Latn")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "xx", in: ["xx-Foo", "xx-Bar"], preferred: [:]), "xx-Foo")
        XCTAssertEqual(TinyASRLanguageCodes.defaultCode(for: "uz", in: ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]), "uz-Latn")
        XCTAssertEqual(TinyASRLanguageCodes.defaultCode(for: "ar", in: arabic), "ar")
    }

    /// A label is its own code where the pack has it, else the default above; nil where the pack has none.
    func testALabelIsThePacksCode() {
        let uzbek = ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "ru", in: ["en", "ru", "uk"], preferred: [:]), "ru")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: [:]), "uz-Latn")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: ["uz": "uz-Cyrl"]), "uz-Cyrl")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: ["uz": "uz-Arab"]), "uz-Latn")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: ["en", "uz-Cyrl", "uz-Arab"], preferred: [:]), "uz-Cyrl")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "en", in: uzbek, preferred: ["uz": "uz-Cyrl"]), "en")
        XCTAssertNil(TinyASRLanguageCodes.code(for: "km", in: ["en", "ru", "uk"], preferred: [:]))
        XCTAssertEqual(TinyASRLanguageCodes.label(of: "uz-Latin-Russian"), "uz")
        XCTAssertEqual(TinyASRLanguageCodes.label(of: "ru"), "ru")
    }

    /// The server's version-3 record lists the Uzbek pack's codes in lower case ("uz-cyrl", "uz-latin-russian",
    /// "uz-latn"; seen 2026-11-24), the pack itself names them "uz-Cyrl", …: a variant picked in Speech to Text from the
    /// record's codes still gets the pack's own code, in the pack's own spelling.
    func testAPreferredCodeMatchesThePacksWhateverItsCase() {
        let uzbek = ["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: ["uz": "uz-cyrl"]), "uz-Cyrl")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: ["uz": "uz-latin-russian"]), "uz-Latin-Russian")
        XCTAssertEqual(TinyASRLanguageCodes.code(for: "uz", in: uzbek, preferred: ["uz": "UZ-LATN"]), "uz-Latn")
    }

    func testBuilderAppendsCommitsAndReplacesPartials() {
        var builder = TinyASRTranscriptBuilder()
        XCTAssertEqual(self.text(builder.apply([.partial(open: [w("Hello")], tail: [])])), DictationTranscript(finalized: "", volatile: "Hello"))
        XCTAssertEqual(self.text(builder.apply([.commit([w("Hello,"), w("world.")]), .partial(open: [], tail: [w("How")])])), DictationTranscript(finalized: "Hello, world.", volatile: " How"))
        XCTAssertEqual(self.text(builder.apply([.commit([w("How"), w("are")]), .partial(open: [], tail: [])])), DictationTranscript(finalized: "Hello, world. How are", volatile: ""))
    }

    /// Khmer is cut into syllables, each with its own times; tinyasr marks the ones written without a space before.
    func testJoinedWordsHaveNoSpace() {
        let events = TinyASREvent.parse(#"[{"type":"commit","words":[{"text":"ក","start":0,"end":0.1},{"text":"ខ","start":0.1,"end":0.2,"join":true}]}]"#)
        guard case let .commit(words)? = events.first else {
            return XCTFail("\(events)")
        }
        XCTAssertEqual(words.map(\.joinsPrevious), [false, true])
        var builder = TinyASRTranscriptBuilder()
        XCTAssertEqual(self.text(builder.apply(events)), DictationTranscript(finalized: "កខ", volatile: ""))
        // Joined across a commit and into the partial too.
        let more = TinyASREvent.parse(#"[{"type":"commit","words":[{"text":"គ","start":0.2,"end":0.3,"join":true}]},{"type":"partial","open":[{"text":"ឃ","start":0.3,"end":0.4,"join":true}],"tail":[]}]"#)
        XCTAssertEqual(self.text(builder.apply(more)), DictationTranscript(finalized: "កខគ", volatile: "ឃ"))
    }

    func testLabelsAreTheModels() throws {
        XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "ru_RU"), "ru")
        XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "zh-Hans-CN"), "zh")
        // Cantonese is a class of its own in v12; Apple names it zh-HK (and yue-CN).
        XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "zh-HK"), "yue")
        XCTAssertEqual(DictationLanguageLabel.label(forIdentifier: "yue-CN"), "yue")
        // Every mapped label of v12's languages is one tinylid really has.
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        for identifier in ["en-US", "ru_RU", "uk-UA", "es-ES", "it-IT", "pt-BR", "zh-Hans-CN", "zh-HK", "de-DE", "fr-FR", "ja-JP", "ko-KR", "uz-UZ", "fa-IR", "km-KH"] {
            XCTAssertTrue(lid.languages.contains(DictationLanguageLabel.label(forIdentifier: identifier)), identifier)
        }
        // Arabic has a class since `dc720ee` (59 languages); one outside them has none: `other` stands for it.
        XCTAssertTrue(lid.languages.contains(DictationLanguageLabel.label(forIdentifier: "ar-SA")))
        XCTAssertFalse(lid.languages.contains(DictationLanguageLabel.label(forIdentifier: "sw-KE")))
        XCTAssertTrue(lid.languages.contains("other"))
    }

    /// tinyasr 9's packs (2026-12-09): a keyboard of each of their languages is a label the pack writes, and one tinylid
    /// has where it has the language. Norway's keyboards and system language are Bokmål ("nb") or Nynorsk ("nn"), which
    /// tinylid and the pack ("no-Bokmål", "no-Nynorsk") call "no".
    func testEveryNewPacksKeyboardIsItsLabel() throws {
        let packs: [String: [String]] = [
            "bg-sr-hr-bs-sl-mk": ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"],
            "he": ["he"],
            "hi-mr-ur": ["hi", "hi-Deva", "mr", "mr-Deva", "ur"],
            "ja": ["ja", "ja-Hira", "ja-Kana"],
            "kk-ky": ["kk", "ky"],
            "ko": ["ko"],
            "nl-sv-no-da-is-af": ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"],
            "pl-cs-sk": ["pl", "cs", "sk"],
            "tr-az": ["tr", "az"],
            "vi": ["vi"],
            "zh": ["zh-Hans", "zh-Hant"]
        ]
        let keyboards: [String: String] = [
            "bg_BG": "bg-sr-hr-bs-sl-mk", "sr_RS": "bg-sr-hr-bs-sl-mk", "sr-Latn": "bg-sr-hr-bs-sl-mk", "hr_HR": "bg-sr-hr-bs-sl-mk",
            "bs_BA": "bg-sr-hr-bs-sl-mk", "sl_SI": "bg-sr-hr-bs-sl-mk", "mk_MK": "bg-sr-hr-bs-sl-mk", "he_IL": "he",
            "hi_IN": "hi-mr-ur", "mr_IN": "hi-mr-ur", "ur_PK": "hi-mr-ur", "ja_JP": "ja", "kk_KZ": "kk-ky", "ky_KG": "kk-ky",
            "ko_KR": "ko", "nl_NL": "nl-sv-no-da-is-af", "sv_SE": "nl-sv-no-da-is-af", "nb_NO": "nl-sv-no-da-is-af",
            "nn_NO": "nl-sv-no-da-is-af", "nb-NO": "nl-sv-no-da-is-af", "da_DK": "nl-sv-no-da-is-af", "is_IS": "nl-sv-no-da-is-af",
            "af_ZA": "nl-sv-no-da-is-af", "pl_PL": "pl-cs-sk", "cs_CZ": "pl-cs-sk", "sk_SK": "pl-cs-sk", "tr_TR": "tr-az",
            "az_AZ": "tr-az", "vi_VN": "vi", "zh_Hans-CN": "zh", "zh_Hant-TW": "zh"
        ]
        let lid = try XCTUnwrap(TinyLIDModel(data: try Data(contentsOf: TestResources.tinylidModelURL)))
        // 64739ce: no class for Afrikaans or Kyrgyz (`other` stands for them, as for any language it lacks)
        let notInTinylid: Set<String> = ["af", "ky"]
        for (keyboard, pack) in keyboards {
            let label = DictationLanguageLabel.label(forIdentifier: keyboard)
            XCTAssertTrue(packs[pack, default: []].contains(where: { TinyASRLanguageCodes.label(of: $0) == label }), "\(keyboard) → \(label)")
            XCTAssertEqual(lid.languages.contains(label), !notInTinylid.contains(label), "\(keyboard) → \(label)")
        }
        XCTAssertEqual(TinyASRLanguageCodes.code(for: DictationLanguageLabel.label(forIdentifier: "nb_NO"), in: packs["nl-sv-no-da-is-af"]!, preferred: [:]), "no-Bokmål")
    }

    func testAudioStoreCapsAndDiscards() {
        var store = DictationAudioStore(capacitySeconds: 1.0)
        store.append([Float](repeating: 0.1, count: 24000))
        XCTAssertEqual(store.startIndex, 8000)
        XCTAssertEqual(store.endIndex, 24000)
        XCTAssertEqual(store.droppedSampleCount, 8000)
        XCTAssertEqual(store.samples(from: 0, to: 9000).count, 1000)
        store.discard(before: 20000)
        XCTAssertEqual(store.startIndex, 20000)
        XCTAssertEqual(store.samples(from: 0, to: 30000).count, 4000)
    }

    /// An arm64 Mac has `dotprod`.
    func testHostSupportsTinyASR() {
        XCTAssertTrue(DictationDeviceCapability.supportsTinyASR)
    }
}
