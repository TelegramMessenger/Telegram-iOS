import Foundation
import XCTest
import ChatInputDictationEngine

/// What each record of `messages.getTranscriptionModels` is.
final class SpeechModelCatalogTests: XCTestCase {
    /// The seven records the server returned on 2026-11-16 (the spec's table), the document ids as probed.
    static let serverRecords: [SpeechModelRecord] = [
        SpeechModelRecord(documentId: 5456570613139286127, languages: ["tinylid"], version: 1, size: 3_859_718, fileName: "tinylid.bin.gz"),
        SpeechModelRecord(documentId: 5456570613139286128, languages: ["silero-vad"], version: 1, size: 1_945_092, fileName: "silero_vad.onnx.gz"),
        SpeechModelRecord(documentId: 5456570613139286129, languages: ["en", "ru", "uk"], version: 1, size: 31_227_550, fileName: "en-ru-uk.tzf.gz"),
        SpeechModelRecord(documentId: 5456570613139286130, languages: ["es", "it", "pt"], version: 1, size: 32_201_827, fileName: "en-es-it-pt.tzf.gz"),
        SpeechModelRecord(documentId: 5456570613139286132, languages: ["uz"], version: 1, size: 31_070_412, fileName: "en-ru-uz.tzf.gz"),
        SpeechModelRecord(documentId: 5456570613139286134, languages: ["fa"], version: 1, size: 30_123_498, fileName: "en-fa.tzf.gz"),
        SpeechModelRecord(documentId: 5456570613139286135, languages: ["km"], version: 1, size: 30_127_681, fileName: "en-km.tzf.gz")
    ]

    func testTheServersRecords() {
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords)
        XCTAssertEqual(catalog.languageIdentifier?.fileName, "tinylid.bin.gz")
        XCTAssertEqual(catalog.voiceActivity?.fileName, "silero_vad.onnx.gz")
        XCTAssertEqual(catalog.packs.count, 5)
        XCTAssertEqual(catalog.packLanguages, ["en", "ru", "uk", "es", "it", "pt", "uz", "fa", "km"])
        XCTAssertTrue(catalog.offersLanguageChoice)
        XCTAssertEqual(catalog.languageIdentifier?.unzippedFileName, "tinylid.bin")
        XCTAssertNil(catalog.languageIdentifier?.pack)
        XCTAssertEqual(catalog.pack(for: "ru")?.pack, TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"]))
        XCTAssertEqual(catalog.pack(for: "ru")?.line, "en,ru,uk")
    }

    /// tinyasr 3's Uzbek pack names its scripts; should the server's record list them ("uz-Latn", "uz-Cyrl",
    /// "uz-Latin-Russian") rather than "uz", the pack is still Uzbek's, its languages the dictation's labels.
    func testARecordListingScriptsIsItsLanguagesPack() {
        let uzbek = SpeechModelRecord(documentId: 1, languages: ["uz-Latn", "uz-Latin-Russian", "uz-Cyrl"], version: 3, size: 34_192_850, fileName: "uz.tzf.gz")
        XCTAssertEqual(uzbek.labels, ["uz"])
        XCTAssertEqual(uzbek.pack, TinyASRPack(name: "uz", languages: ["uz"]))
        let catalog = SpeechModelCatalog(records: [uzbek])
        XCTAssertEqual(catalog.packs, [uzbek])
        XCTAssertEqual(catalog.packLanguages, ["uz"])
        XCTAssertEqual(catalog.listedPackLanguages, ["uz"])
        XCTAssertEqual(catalog.pack(for: "uz")?.fileName, "uz.tzf.gz")
        // Its line is the labels' (the review of the tinyasr 3 update, I1): the same line as version 2's en-ru-uz
        // record, so a downloaded en-ru-uz serves until the new file is in, as any update of a line does, rather
        // than being pruned as a line no longer listed.
        let older = SpeechModelRecord(documentId: 2, languages: ["uz"], version: 2, size: 31_070_412, fileName: "en-ru-uz.tzf.gz")
        XCTAssertEqual(uzbek.line, "uz")
        XCTAssertEqual(uzbek.line, older.line)
        // The markers' lines stay as listed: "silero-vad" is no language, so not "silero".
        XCTAssertEqual(SpeechModelCatalogTests.serverRecords[1].line, "silero-vad")
        XCTAssertEqual(SpeechModelCatalogTests.serverRecords[0].line, "tinylid")
        XCTAssertEqual(SpeechModelCatalogTests.serverRecords[2].line, "en,ru,uk")
    }

    /// The server lists version 2's Uzbek record ("uz") beside version 3's ("uz-cyrl", "uz-latin-russian", "uz-latn";
    /// seen 2026-11-24, version 2 first): one line, so one pack, the newest. Before, `pack(for: "uz")` took version 2,
    /// whose file version 3's download then replaces (fetched again at the next dictation), and Speech to Text's
    /// variant menu saw no variants.
    func testALineIsItsNewestRecord() {
        let older = SpeechModelRecord(documentId: 2, languages: ["uz"], version: 2, size: 32_201_827, fileName: "uz.tzf.gz")
        let newer = SpeechModelRecord(documentId: 3, languages: ["uz-cyrl", "uz-latin-russian", "uz-latn"], version: 3, size: 34_192_850, fileName: "uz.tzf.gz")
        let english = SpeechModelCatalogTests.serverRecords[2]
        for records in [[english, older, newer], [english, newer, older]] {
            let catalog = SpeechModelCatalog(records: records)
            XCTAssertEqual(catalog.packs, [english, newer])
            XCTAssertEqual(catalog.pack(for: "uz")?.documentId, 3)
            XCTAssertEqual(catalog.packLanguages, ["en", "ru", "uk", "uz"])
        }
    }

    func testALanguagesPackIsTheRecordListingIt() {
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords)
        XCTAssertEqual(catalog.pack(for: "en")?.fileName, "en-ru-uk.tzf.gz")
        XCTAssertEqual(catalog.pack(for: "pt")?.fileName, "en-es-it-pt.tzf.gz")
        XCTAssertEqual(catalog.pack(for: "uz")?.fileName, "en-ru-uz.tzf.gz")
        XCTAssertNil(catalog.pack(for: "de"))
        // The markers are no language's pack.
        XCTAssertNil(catalog.pack(for: "tinylid"))
    }

    /// The server lists only what this build's tinyasr reads (it is asked with `tinyasr_version()`), and since version 3 a
    /// pack names its own languages: a pack in any language is offered (the guide of 2026-11-24, "the server's list is
    /// the source of truth"; version 6 added Arabic, Indonesian-Malay and French-German, which a fixed list kept out).
    func testAPackInAnyLanguageTheServerListsIsOffered() {
        let arabic = SpeechModelRecord(documentId: 9, languages: ["ar"], version: 6, size: 31_301_696, fileName: "ar.tzf.gz")
        let frenchGerman = SpeechModelRecord(documentId: 10, languages: ["fr", "de"], version: 6, size: 32_274_593, fileName: "fr-de.tzf.gz")
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords + [arabic, frenchGerman])
        XCTAssertEqual(catalog.packs.count, 7)
        XCTAssertEqual(catalog.pack(for: "ar"), arabic)
        XCTAssertEqual(catalog.pack(for: "de"), frenchGerman)
        XCTAssertTrue(catalog.packLanguages.isSuperset(of: ["ar", "fr", "de"]))
        XCTAssertTrue(catalog.listedPackLanguages.isSuperset(of: ["ar", "fr", "de"]))
    }

    /// The guide's §3.3 (2026-11-24): the server lists the old `id` (version 3) beside `id-ms` (version 5; seen
    /// 2026-11-24, `id` first). A model one other model holds with more languages is superseded and dropped, so
    /// Indonesian's model is `id-ms`.
    func testAModelAnotherHoldsWithMoreIsDropped() {
        let indonesian = SpeechModelRecord(documentId: 20, languages: ["id"], version: 3, size: 31_305_909, fileName: "id.tzf.gz")
        let indonesianMalay = SpeechModelRecord(documentId: 21, languages: ["id", "ms"], version: 5, size: 31_307_751, fileName: "id-ms.tzf.gz")
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords + [indonesian, indonesianMalay])
        XCTAssertFalse(catalog.packs.contains(indonesian))
        XCTAssertEqual(catalog.pack(for: "id"), indonesianMalay)
        XCTAssertEqual(catalog.pack(for: "ms"), indonesianMalay)
        XCTAssertEqual(catalog.packs.count, 6)
    }

    /// The guide's own example: a model whose every language is offered at least as well elsewhere, and one better, is
    /// dropped. The old en-ru-uz's Russian is en-ru-uk's as well (quality 2 each), its Uzbek better written by the
    /// three-variant `uz` (2 × 3 + 1 = 7 against 2).
    func testAModelOfferedBetterElsewhereIsDropped() {
        let enRuUk = SpeechModelRecord(documentId: 30, languages: ["en", "ru", "uk"], version: 2, size: 33_400_924, fileName: "en-ru-uk.tzf.gz")
        let enRuUz = SpeechModelRecord(documentId: 31, languages: ["ru", "uz"], version: 1, size: 31_070_412, fileName: "en-ru-uz.tzf.gz")
        let uzbek = SpeechModelRecord(documentId: 32, languages: ["uz-cyrl", "uz-latin-russian", "uz-latn"], version: 3, size: 34_192_850, fileName: "uz-v3.tzf.gz")
        let catalog = SpeechModelCatalog(records: [enRuUz, enRuUk, uzbek])
        XCTAssertEqual(catalog.packs, [enRuUk, uzbek])
        XCTAssertEqual(catalog.pack(for: "ru"), enRuUk)
        XCTAssertEqual(catalog.pack(for: "uz"), uzbek)
        XCTAssertEqual(SpeechModelCatalog.quality(of: uzbek, for: "uz"), 7)
        XCTAssertEqual(SpeechModelCatalog.quality(of: enRuUz, for: "uz"), 2)
        XCTAssertEqual(SpeechModelCatalog.quality(of: enRuUk, for: "en"), 2)
    }

    /// The guide's §3.3: a downloaded model the server no longer lists stays usable, after the listed ones, unless it is
    /// superseded. (The library hands its downloaded packs the list doesn't name to the catalog as `unlisted`.)
    func testADownloadedModelTheServerNoLongerListsStaysUsable() {
        let arabic = SpeechModelRecord(documentId: 40, languages: ["ar"], version: 4, size: 31_301_696, fileName: "ar.tzf.gz")
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords, unlisted: [arabic])
        XCTAssertEqual(catalog.packs.last, arabic)
        XCTAssertEqual(catalog.pack(for: "ar"), arabic)
        XCTAssertEqual(catalog.records, SpeechModelCatalogTests.serverRecords)
    }

    /// An unlisted model another one supersedes is no pack (the old `id` beside a listed `id-ms`), and an unlisted
    /// older file of a listed line isn't one either (it serves the line until the listed one is in).
    func testAnUnlistedSupersededOrOlderModelIsNoPack() {
        let indonesian = SpeechModelRecord(documentId: 20, languages: ["id"], version: 3, size: 31_305_909, fileName: "id.tzf.gz")
        let indonesianMalay = SpeechModelRecord(documentId: 21, languages: ["id", "ms"], version: 5, size: 31_307_751, fileName: "id-ms.tzf.gz")
        XCTAssertFalse(SpeechModelCatalog(records: [indonesianMalay], unlisted: [indonesian]).packs.contains(indonesian))
        let olderEnRuUk = SpeechModelRecord(documentId: 1, languages: ["en", "ru", "uk"], version: 1, size: 31_227_550, fileName: "en-ru-uk.tzf.gz")
        let enRuUk = SpeechModelRecord(documentId: 2, languages: ["en", "ru", "uk"], version: 2, size: 33_400_924, fileName: "en-ru-uk.tzf.gz")
        XCTAssertEqual(SpeechModelCatalog(records: [enRuUk], unlisted: [olderEnRuUk]).packs, [enRuUk])
    }

    /// Unlisted models come after the listed ones (§3.3), and never displace them (the review of phase 2, finding 1):
    /// a withdrawn Uzbek v3 still on the device doesn't hide the listed v2 (the line is the listed record's; the v3 file
    /// serves until v2 is in), and an unlisted en-ru-uk doesn't drop listed en, ru and uk packs as "superseded".
    func testUnlistedModelsNeverDisplaceListedOnes() {
        let uzbekV2 = SpeechModelRecord(documentId: 50, languages: ["uz"], version: 2, size: 1, fileName: "uz.tzf.gz")
        let uzbekV3 = SpeechModelRecord(documentId: 51, languages: ["uz-cyrl", "uz-latin-russian", "uz-latn"], version: 3, size: 1, fileName: "uz-v3.tzf.gz")
        XCTAssertEqual(SpeechModelCatalog(records: [uzbekV2], unlisted: [uzbekV3]).packs, [uzbekV2])
        let en = SpeechModelRecord(documentId: 60, languages: ["en"], version: 7, size: 1, fileName: "en.tzf.gz")
        let ru = SpeechModelRecord(documentId: 61, languages: ["ru"], version: 7, size: 1, fileName: "ru.tzf.gz")
        let uk = SpeechModelRecord(documentId: 62, languages: ["uk"], version: 7, size: 1, fileName: "uk.tzf.gz")
        let enRuUk = SpeechModelRecord(documentId: 63, languages: ["en", "ru", "uk"], version: 6, size: 1, fileName: "en-ru-uk.tzf.gz")
        let catalog = SpeechModelCatalog(records: [en, ru, uk], unlisted: [enRuUk])
        XCTAssertEqual(Array(catalog.packs.prefix(3)), [en, ru, uk])
        XCTAssertEqual(catalog.pack(for: "ru"), ru)
    }

    /// The gate counts the list's own models (§2.1: the list must hold one): an unlisted pack doesn't keep it open.
    func testOnlyTheListsOwnModelsOfferSpeech() {
        let markers = Array(SpeechModelCatalogTests.serverRecords.prefix(2))
        let arabic = SpeechModelRecord(documentId: 40, languages: ["ar"], version: 4, size: 1, fileName: "ar.tzf.gz")
        XCTAssertFalse(SpeechModelCatalog(records: markers, unlisted: [arabic]).offersSpeech)
    }

    /// Two tinylid records (an older and a newer): the newest is the one (the review of phase 2, finding 2: each
    /// download replaced the other's file, as Uzbek's v2 and v3 did).
    func testTheNewestLanguageIdentifierIsTheOne() {
        let old = SpeechModelRecord(documentId: 70, languages: ["tinylid"], version: 1, size: 1, fileName: "tinylid.bin.gz")
        let new = SpeechModelRecord(documentId: 71, languages: ["tinylid"], version: 5, size: 1, fileName: "tinylid.bin.gz")
        XCTAssertEqual(SpeechModelCatalog(records: [old, new]).languageIdentifier, new)
        XCTAssertEqual(SpeechModelCatalog(records: [new, old]).languageIdentifier, new)
    }

    func testNoLanguageIdentifierNoOffer() {
        let withoutTinylid = SpeechModelCatalog(records: Array(SpeechModelCatalogTests.serverRecords.dropFirst()))
        XCTAssertFalse(withoutTinylid.offersLanguageChoice)
        let withoutVAD = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords.filter { $0.languages != ["silero-vad"] })
        XCTAssertFalse(withoutVAD.offersLanguageChoice)
    }

    func testAnEmptyListOffersNothing() {
        let catalog = SpeechModelCatalog(records: [])
        XCTAssertFalse(catalog.offersLanguageChoice)
        XCTAssertTrue(catalog.packs.isEmpty)
        XCTAssertTrue(catalog.packLanguages.isEmpty)
        XCTAssertNil(catalog.pack(for: "en"))
    }

    /// What routing ranks a pack by for each language it writes (the guide's §3.3), for the listed packs.
    func testPackQualitiesAreEachLanguagesQuality() {
        let enru = SpeechModelRecord(documentId: 1, languages: ["en", "ru", "uk"], version: 1, size: 1000, fileName: "en-ru-uk.tzf.gz")
        let uz = SpeechModelRecord(documentId: 2, languages: ["uz-Latn", "uz-Cyrl"], version: 1, size: 1000, fileName: "uz-v3.tzf.gz")
        let catalog = SpeechModelCatalog(records: [enru, uz])
        let qualities = catalog.packQualities
        XCTAssertEqual(qualities[enru.pack!], ["en": 2, "ru": 2, "uk": 2])
        XCTAssertEqual(qualities[uz.pack!], ["uz": 5])
    }
}
