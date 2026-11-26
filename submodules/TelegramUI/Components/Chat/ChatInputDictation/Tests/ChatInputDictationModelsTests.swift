import XCTest
@testable import ChatInputDictation
import ChatInputDictationEngine
import TelegramUIPreferences

final class ChatInputDictationModelsTests: XCTestCase {
    /// Most voice recordings never become a dictation: the models loaded ahead for one must not stay loaded for good.
    func testPrepareArmsTheIdleRelease() {
        ChatInputDictationModels.dictationEnded()
        ChatInputDictationModels.cancelIdleRelease()
        XCTAssertFalse(ChatInputDictationModels.isIdleReleaseScheduled)
        ChatInputDictationModels.prepare(leadingLanguage: nil)
        XCTAssertTrue(ChatInputDictationModels.isIdleReleaseScheduled)
        // A dictation that starts keeps them.
        ChatInputDictationModels.dictationStarted()
        XCTAssertFalse(ChatInputDictationModels.isIdleReleaseScheduled)
        // A recording meanwhile leaves the dictation's hold; its end arms the release.
        ChatInputDictationModels.prepare(leadingLanguage: nil)
        XCTAssertFalse(ChatInputDictationModels.isIdleReleaseScheduled)
        ChatInputDictationModels.dictationEnded()
        XCTAssertTrue(ChatInputDictationModels.isIdleReleaseScheduled)
    }

    /// Debug Settings ▸ Delete Downloaded while a dictation or a transcription uses the models: they stay loaded (the
    /// mapped files outlive their names) until the use ends (deferred minor 4).
    func testDeletingWhileInUseKeepsTheLoadedModels() {
        ChatInputDictationModels.dictationStarted()
        XCTAssertFalse(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        ChatInputDictationModels.dictationEnded()
        XCTAssertTrue(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        ChatInputDictationModels.holdModels()
        XCTAssertFalse(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        ChatInputDictationModels.releaseModelsWhenIdle()
        XCTAssertTrue(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
    }

    /// A dictation and a message transcription overlap: either one ending leaves the other's hold (and no idle release
    /// is scheduled under it). A dictation that ends twice (cancelled after it completed) ends once.
    func testOverlappingUsesKeepTheirHolds() {
        ChatInputDictationModels.dictationStarted()
        ChatInputDictationModels.holdModels()
        ChatInputDictationModels.releaseModelsWhenIdle()
        XCTAssertFalse(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        XCTAssertFalse(ChatInputDictationModels.isIdleReleaseScheduled)
        ChatInputDictationModels.holdModels()
        ChatInputDictationModels.dictationEnded()
        ChatInputDictationModels.dictationEnded()
        XCTAssertFalse(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        XCTAssertFalse(ChatInputDictationModels.isIdleReleaseScheduled)
        ChatInputDictationModels.releaseModelsWhenIdle()
        XCTAssertTrue(ChatInputDictationModels.releasesLoadedModelsOnDeletion)
        XCTAssertTrue(ChatInputDictationModels.isIdleReleaseScheduled)
    }

    /// Dictation is offered once the server's list has tinylid and Silero VAD, before they are on the device: they
    /// download when a dictation starts (spec 2026-11-16).
    func testIsAvailableFollowsTheCatalog() {
        XCTAssertEqual(ChatInputDictationModels.isAvailable, ChatInputDictationModels.catalog.offersLanguageChoice)
    }

    /// The store finds what the library has: tinylid, the VAD and each pack, keyed by the pack its record is.
    func testLocationsFromTheCatalog() {
        let records = [
            SpeechModelRecord(documentId: 1, languages: ["tinylid"], version: 1, size: 10, fileName: "tinylid.bin.gz"),
            SpeechModelRecord(documentId: 2, languages: ["silero-vad"], version: 1, size: 10, fileName: "silero_vad.onnx.gz"),
            SpeechModelRecord(documentId: 3, languages: ["en", "ru", "uk"], version: 1, size: 10, fileName: "en-ru-uk.tzf.gz"),
            SpeechModelRecord(documentId: 4, languages: ["fa"], version: 1, size: 10, fileName: "en-fa.tzf.gz")
        ]
        let downloaded: [Int64: URL] = [1: URL(fileURLWithPath: "/m/1-tinylid.bin"), 3: URL(fileURLWithPath: "/m/3-en-ru-uk.tzf")]
        let locations = ChatInputDictationModels.locations(catalog: SpeechModelCatalog(records: records), localURL: { downloaded[$0.documentId] })
        XCTAssertEqual(locations.languageIdentifier, downloaded[1])
        XCTAssertNil(locations.voiceActivity)
        XCTAssertEqual(locations.packs, [TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"]): downloaded[3]!])
    }

    /// Review Focus 4: a test-DC account gets an empty list; the list (and its fetcher) is a production account's, the
    /// primary when it is one (-1), else the first other.
    func testProductionAccountIsChosen() {
        XCTAssertEqual(ChatInputDictationModels.productionAccountIndex(primaryIsTest: true, accountsAreTest: [true, false]), 1)
        XCTAssertEqual(ChatInputDictationModels.productionAccountIndex(primaryIsTest: false, accountsAreTest: [true]), -1)
        XCTAssertNil(ChatInputDictationModels.productionAccountIndex(primaryIsTest: true, accountsAreTest: [true]))
        XCTAssertEqual(ChatInputDictationModels.productionAccountIndex(primaryIsTest: nil, accountsAreTest: [false]), 0)
        XCTAssertNil(ChatInputDictationModels.productionAccountIndex(primaryIsTest: nil, accountsAreTest: []))
    }

    /// The guide: an update to a file already there downloads only on Wi-Fi, with Wi-Fi auto-download on.
    func testUpdatesNeedWifiAndAutoDownload() {
        var settings = MediaAutoDownloadSettings.defaultSettings
        settings.wifi.enabled = true
        XCTAssertTrue(ChatInputDictationModels.updatesAllowed(isWifi: true, settings: settings))
        XCTAssertFalse(ChatInputDictationModels.updatesAllowed(isWifi: false, settings: settings))
        settings.wifi.enabled = false
        XCTAssertFalse(ChatInputDictationModels.updatesAllowed(isWifi: true, settings: settings))
    }
}
