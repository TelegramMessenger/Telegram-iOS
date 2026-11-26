import Foundation
import XCTest
import ChatInputDictationEngine

final class DictationModelStoreTests: XCTestCase {
    static func embeddedLocations() -> DictationModelStore.Locations {
        var packs: [TinyASRPack: URL] = [:]
        for pack in TestResources.allPacks {
            packs[pack] = TestResources.modelURL(pack.name + ".tzf")
        }
        return DictationModelStore.Locations(languageIdentifier: TestResources.tinylidModelURL, voiceActivity: TestResources.voiceActivityModelURL, packs: packs)
    }

    private func load(_ store: DictationModelStore, _ pack: TinyASRPack) -> TinyASRModels? {
        let expectation = self.expectation(description: pack.name)
        var result: TinyASRModels?
        store.recognizerModels(pack) { models in
            result = models
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 10.0)
        return result
    }

    func testStoreKeepsOnePackLoaded() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        XCTAssertEqual(store.availablePacks, Set(TestResources.allPacks))
        XCTAssertTrue(store.isLanguageIdentifierAvailable)
        let first = self.load(store, TestResources.pack("en-ru-uk"))
        XCTAssertNotNil(first)
        XCTAssertEqual(store.loadedPacks, [TestResources.pack("en-ru-uk")])
        // Loaded once: the same instance.
        XCTAssertTrue(self.load(store, TestResources.pack("en-ru-uk")) === first)
        XCTAssertNotNil(self.load(store, TestResources.pack("en-es-it-pt")))
        XCTAssertEqual(store.loadedPacks, [TestResources.pack("en-es-it-pt")])
        store.releaseLoadedModels()
        XCTAssertEqual(store.loadedPacks, [])
    }

    /// A loaded pack reports its file's own codes (the guide's §3.1), for the library to keep: the Uzbek model names
    /// English, which its record doesn't.
    func testALoadReportsTheFilesOwnCodes() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        var reported: [(URL, [String])] = []
        store.loaded = { url, codes in
            reported.append((url, codes))
        }
        XCTAssertNotNil(self.load(store, TestResources.pack("uz")))
        XCTAssertEqual(reported.map(\.0), [TestResources.modelURL("uz.tzf")])
        XCTAssertEqual(reported.map(\.1), [["en", "uz-Latn", "uz-Latin-Russian", "uz-Cyrl"]])
        // Loaded already: not again.
        XCTAssertNotNil(self.load(store, TestResources.pack("uz")))
        XCTAssertEqual(reported.count, 1)
    }

    /// With Auto-Detect off and several languages checked, tinylid chooses among those alone (`TinyLIDIdentifier`'s
    /// `restrictedTo`, `tinylid_restrict`): the user's rule of 2026-11-24, one language per tinyasr session, means the
    /// dictation must know which. Ukrainian speech among ru and en counts as Russian.
    func testARestrictedIdentifierChoosesAmongItsLanguages() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let done = self.expectation(description: "scores")
        var restricted: [String: Double]?
        TinyLIDIdentifier(store: store, restrictedTo: ["ru", "en"]).identify(TestResources.clip("uk.wav"), exact: false) { scores in
            restricted = scores
            done.fulfill()
        }
        self.wait(for: [done], timeout: 60.0)
        XCTAssertEqual(restricted?.max(by: { $0.value < $1.value })?.key, "ru", "\(restricted ?? [:])")
        XCTAssertEqual(restricted?["uk"] ?? 1.0, 0.0, accuracy: 1e-6)
    }

    /// The store loads a pack with the device's threads (`DictationDeviceCapability.tinyASRThreads`).
    func testStoreLoadsAPackWithTheDevicesThreads() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let models = try XCTUnwrap(self.load(store, TestResources.pack("en-ru-uk")))
        XCTAssertEqual(models.threads, DictationDeviceCapability.tinyASRThreads)
    }

    /// Review Focus 3: an updated pack arrives as a new file while a dictation runs on the old one. The next load reads
    /// the new file; the old models stay usable for whoever holds them.
    func testUpdatedPackLoadsTheNewFile() throws {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var locations: DictationModelStore.Locations
            init(_ locations: DictationModelStore.Locations) {
                self.locations = locations
            }
        }
        let pack = TestResources.pack("en-ru-uk")
        let box = Box(DictationModelStoreTests.embeddedLocations())
        let store = DictationModelStore(locations: {
            box.lock.lock()
            defer { box.lock.unlock() }
            return box.locations
        })
        let old = try XCTUnwrap(self.load(store, pack))
        let folder = GzipTestHelper.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("4-en-ru-uk.tzf")
        try FileManager.default.copyItem(at: TestResources.modelURL("en-ru-uk.tzf"), to: copy)
        box.lock.lock()
        box.locations.packs[pack] = copy
        box.lock.unlock()
        let new = try XCTUnwrap(self.load(store, pack))
        XCTAssertFalse(new === old)
        XCTAssertTrue(self.load(store, pack) === new)
        let stream = try XCTUnwrap(TinyASRStream(models: old, languages: ["ru"], startLanguage: "ru", beam: 1))
        let _ = stream.push(TestResources.clip("ru.wav"))
    }

    /// The files arrive after the store is made (downloads): it looks them up at every load.
    func testLocationsAreReadAtLoad() {
        var current = DictationModelStore.Locations(languageIdentifier: nil, voiceActivity: TestResources.voiceActivityModelURL)
        let store = DictationModelStore(locations: { current })
        let pack = TestResources.pack("en-ru-uk")
        XCTAssertNil(self.load(store, pack))
        current.packs[pack] = TestResources.modelURL("en-ru-uk.tzf")
        XCTAssertNotNil(self.load(store, pack))
    }

    /// A file that is there but won't load is reported, so the library can refuse it.
    func testAFileThatWontLoadIsReported() throws {
        let truncated = GzipTestHelper.temporaryFolder().appendingPathComponent("en-ru-uk.tzf")
        try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf")).prefix(1000).write(to: truncated)
        let pack = TestResources.pack("en-ru-uk")
        let store = DictationModelStore(locations: DictationModelStore.Locations(voiceActivity: TestResources.voiceActivityModelURL, packs: [pack: truncated]))
        var reported: [URL] = []
        let lock = NSLock()
        store.refused = { url in
            lock.lock()
            reported.append(url)
            lock.unlock()
        }
        XCTAssertNil(self.load(store, pack))
        lock.lock()
        XCTAssertEqual(reported, [truncated])
        lock.unlock()
    }

    func testTheVoiceActivityModelIsFound() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        XCTAssertTrue(store.isVoiceActivityAvailable)
        XCTAssertTrue(store.isLanguageChoiceAvailable)
    }

    /// Offering dictation needs tinylid and the VAD: every dictation uses both.
    func testLanguageChoiceNeedsTheVoiceActivityModel() {
        let embedded = DictationModelStoreTests.embeddedLocations()
        let store = DictationModelStore(locations: DictationModelStore.Locations(languageIdentifier: embedded.languageIdentifier))
        XCTAssertTrue(store.isLanguageIdentifierAvailable)
        XCTAssertFalse(store.isVoiceActivityAvailable)
        XCTAssertFalse(store.isLanguageChoiceAvailable)
    }

    func testStoreWithoutFiles() {
        let store = DictationModelStore(locations: DictationModelStore.Locations())
        XCTAssertFalse(store.isLanguageIdentifierAvailable)
        XCTAssertFalse(store.isLanguageChoiceAvailable)
        XCTAssertEqual(store.availablePacks, [])
        XCTAssertNil(self.load(store, TestResources.pack("en-ru-uk")))
        let expectation = self.expectation(description: "lid")
        store.languageIdentifier { model in
            XCTAssertNil(model)
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 5.0)
    }
}
