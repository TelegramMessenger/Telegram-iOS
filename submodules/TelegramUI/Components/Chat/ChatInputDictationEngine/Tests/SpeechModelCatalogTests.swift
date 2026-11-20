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
