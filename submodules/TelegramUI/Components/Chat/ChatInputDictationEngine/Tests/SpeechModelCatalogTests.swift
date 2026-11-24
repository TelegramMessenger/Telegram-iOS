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

    func testAPackWithAnUnknownLanguageIsIgnored() {
        let kazakh = SpeechModelRecord(documentId: 9, languages: ["kk"], version: 1, size: 30_000_000, fileName: "en-ru-kk.tzf.gz")
        let catalog = SpeechModelCatalog(records: SpeechModelCatalogTests.serverRecords + [kazakh])
        XCTAssertEqual(catalog.packs.count, 5)
        XCTAssertFalse(catalog.packLanguages.contains("kk"))
        XCTAssertNil(catalog.pack(for: "kk"))
        // Still a record of the list (for Debug Settings).
        XCTAssertEqual(catalog.records.count, 8)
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
}
