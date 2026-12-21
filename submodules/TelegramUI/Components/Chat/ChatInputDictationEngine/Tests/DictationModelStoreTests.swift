import Foundation
import XCTest
import ChatInputDictationEngine

/// A host encoder that counts its calls and always declines (tinyasr then encodes on the CPU), for the pack file it
/// was made for.
final class CountingEncoder: TinyASRHostEncoder {
    let url: URL
    private let lock = NSLock()
    private var callCount = 0
    private var passCount = 0

    init(url: URL) {
        self.url = url
    }

    var calls: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.callCount
    }

    var passes: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.passCount
    }

    func beginPass(maxFrames: Int) {
        self.lock.lock()
        self.passCount += 1
        self.lock.unlock()
    }

    func encode(features: UnsafePointer<Float>, frames: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Int {
        self.lock.lock()
        self.callCount += 1
        self.lock.unlock()
        return 0
    }

    func endPass() -> String {
        self.lock.lock()
        self.endCount += 1
        self.lock.unlock()
        return "counting encoder: \(self.calls) calls"
    }

    private var endCount = 0

    var ends: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.endCount
    }
}

/// A log's lines, from any thread.
final class LogLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    var all: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.lines
    }

    func add(_ line: String) {
        self.lock.lock()
        self.lines.append(line)
        self.lock.unlock()
    }
}

/// The store's `hostEncoderMaker` for tests: makes counting encoders and keeps them (until `forget`).
final class CountingEncoderMaker: @unchecked Sendable {
    private let lock = NSLock()
    private var encoders: [CountingEncoder] = []

    var made: [CountingEncoder] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.encoders
    }

    func make(_ url: URL) -> TinyASRHostEncoder? {
        let encoder = CountingEncoder(url: url)
        self.lock.lock()
        self.encoders.append(encoder)
        self.lock.unlock()
        return encoder
    }

    func forget() {
        self.lock.lock()
        self.encoders = []
        self.lock.unlock()
    }
}

/// A host classifier for tests: answers what `answer` gives for the class count (nil: refuses), counts its calls, and can
/// hold a call until `release` is signalled.
final class CountingClassifier: TinyLIDHostClassifier, @unchecked Sendable {
    let url: URL
    private let lock = NSLock()
    private var count = 0
    var answer: (Int) -> [Float]?
    var holdsCalls = false
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let refusal = "refused in the test"

    init(url: URL, answer: @escaping (Int) -> [Float]?) {
        self.url = url
        self.answer = answer
    }

    var calls: Int {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.count
    }

    func classify(mel: UnsafePointer<Float>, frames: Int, melBins: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>, count: Int) -> Bool {
        self.lock.lock()
        self.count += 1
        self.lock.unlock()
        if self.holdsCalls {
            self.entered.signal()
            self.release.wait()
        }
        guard let answer = self.answer(count), answer.count == count else {
            return false
        }
        for i in 0 ..< count {
            probabilities[i] = answer[i]
        }
        return true
    }

    /// `share` for `language`, the rest spread over the other classes (tinylid's order).
    static func answer(_ language: String, share: Float) -> (Int) -> [Float]? {
        let languages = TinyLIDModel(data: try! Data(contentsOf: TestResources.tinylidModelURL))!.languages
        return { count in
            guard let index = languages.firstIndex(of: language), count == languages.count else {
                return nil
            }
            var answer = [Float](repeating: (1.0 - share) / Float(count - 1), count: count)
            answer[index] = share
            return answer
        }
    }
}

/// The store's `languageClassifierMaker` for tests.
final class CountingClassifierMaker: @unchecked Sendable {
    private let lock = NSLock()
    private var classifiers: [CountingClassifier] = []
    let answer: (Int) -> [Float]?
    var holdsCalls = false

    init(answer: @escaping (Int) -> [Float]?) {
        self.answer = answer
    }

    var made: [CountingClassifier] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.classifiers
    }

    func make(_ url: URL) -> TinyLIDHostClassifier? {
        let classifier = CountingClassifier(url: url, answer: self.answer)
        classifier.holdsCalls = self.holdsCalls
        self.lock.lock()
        self.classifiers.append(classifier)
        self.lock.unlock()
        return classifier
    }
}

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

    /// Live captions keep two packs (two speakers in languages of different packs): the least recently asked for goes.
    func testAStoreOfTwoPacksLetsGoOfTheLeastRecentlyAskedFor() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), maximumPacks: 2)
        let a = TestResources.pack("en-ru-uk")
        let b = TestResources.pack("en-es-it-pt")
        let c = TestResources.pack("uz")
        var loads: [URL] = []
        store.willLoad = { url in
            loads.append(url)
        }
        let firstA = self.load(store, a)
        XCTAssertNotNil(firstA)
        XCTAssertNotNil(self.load(store, b))
        XCTAssertEqual(store.loadedPacks, [a, b])
        XCTAssertEqual(loads.count, 2)
        // A again: still loaded, and now the most recently asked for.
        XCTAssertTrue(self.load(store, a) === firstA)
        XCTAssertEqual(loads.count, 2)
        // C lets go of B, not A.
        XCTAssertNotNil(self.load(store, c))
        XCTAssertEqual(store.loadedPacks, [a, c])
        XCTAssertEqual(loads.count, 3)
        XCTAssertTrue(self.load(store, a) === firstA)
        XCTAssertNotNil(self.load(store, b))
        XCTAssertEqual(loads.count, 4)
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

    /// `pack`'s models and, made on the store's queue as the transcriber asks for it, its host encoder.
    private func loadWithEncoder(_ store: DictationModelStore, _ pack: TinyASRPack) -> (TinyASRModels?, TinyASRHostEncoder?) {
        let expectation = self.expectation(description: pack.name)
        var result: (TinyASRModels?, TinyASRHostEncoder?) = (nil, nil)
        store.recognizerModels(pack) { models in
            result = (models, store.hostEncoder(for: pack))
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 10.0)
        return result
    }

    func testReleasingTheModelsDropsTheEncoder() throws {
        let maker = CountingEncoderMaker()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        store.hostEncoderMaker = maker.make
        let pack = TestResources.pack("en-ru-uk")
        weak var first: CountingEncoder?
        do {
            let (models, encoder) = self.loadWithEncoder(store, pack)
            XCTAssertNotNil(models)
            first = try XCTUnwrap(encoder as? CountingEncoder)
            XCTAssertTrue(self.loadWithEncoder(store, pack).1 === encoder, "kept with the pack's models")
        }
        XCTAssertEqual(maker.made.count, 1)
        store.releaseLoadedModels()
        let (_, again) = self.loadWithEncoder(store, pack)
        XCTAssertNotNil(again)
        XCTAssertEqual(maker.made.count, 2, "a new encoder for the models loaded again")
        maker.forget()
        XCTAssertNil(first, "the released encoder is gone")
    }

    func testAnotherFileOfThePackMakesANewEncoder() throws {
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
        let maker = CountingEncoderMaker()
        store.hostEncoderMaker = maker.make
        let first = try XCTUnwrap(self.loadWithEncoder(store, pack).1 as? CountingEncoder)
        let folder = GzipTestHelper.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("5-en-ru-uk.tzf")
        try FileManager.default.copyItem(at: TestResources.modelURL("en-ru-uk.tzf"), to: copy)
        box.lock.lock()
        box.locations.packs[pack] = copy
        box.lock.unlock()
        let second = try XCTUnwrap(self.loadWithEncoder(store, pack).1 as? CountingEncoder)
        XCTAssertFalse(second === first)
        XCTAssertEqual(first.url, TestResources.modelURL("en-ru-uk.tzf"))
        XCTAssertEqual(second.url, copy)
    }

    /// tinylid and its host classifier, as the store's queue has them.
    private func languageModels(_ store: DictationModelStore) -> (TinyLIDModel?, TinyLIDHostClassifier?) {
        let expectation = self.expectation(description: "tinylid")
        var result: (TinyLIDModel?, TinyLIDHostClassifier?) = (nil, nil)
        store.languageIdentifier { model in
            result = (model, store.languageClassifier())
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 10.0)
        return result
    }

    /// A model update: the store loads the new tinylid file at its next ask (as a pack's), and makes its classifier,
    /// so the GPU's weights and the CPU's fallback are always one file.
    func testANewTinylidFileGetsANewClassifier() throws {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var locations: DictationModelStore.Locations
            init(_ locations: DictationModelStore.Locations) {
                self.locations = locations
            }
        }
        let box = Box(DictationModelStoreTests.embeddedLocations())
        let store = DictationModelStore(locations: {
            box.lock.lock()
            defer { box.lock.unlock() }
            return box.locations
        })
        let maker = CountingClassifierMaker(answer: { _ in nil })
        store.languageClassifierMaker = maker.make
        let first = try XCTUnwrap(self.languageModels(store).1 as? CountingClassifier)
        XCTAssertTrue(self.languageModels(store).1 === first, "one classifier for one file")
        let folder = GzipTestHelper.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("7-tinylid.bin")
        try FileManager.default.copyItem(at: TestResources.tinylidModelURL, to: copy)
        box.lock.lock()
        box.locations.languageIdentifier = copy
        box.lock.unlock()
        let second = try XCTUnwrap(self.languageModels(store).1 as? CountingClassifier)
        XCTAssertFalse(second === first)
        XCTAssertEqual(first.url, TestResources.tinylidModelURL)
        XCTAssertEqual(second.url, copy)
        XCTAssertEqual(maker.made.count, 2)
    }

    /// A memory warning while a message's verdict runs on the classifier: the call finishes on the classifier it holds,
    /// and the next ask makes a new one.
    func testAClassifierLetGoMidCallStillAnswers() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let maker = CountingClassifierMaker(answer: CountingClassifier.answer("ru", share: 0.9))
        maker.holdsCalls = true
        store.languageClassifierMaker = maker.make
        let (model, host) = self.languageModels(store)
        let lid = try XCTUnwrap(model)
        let classifier = try XCTUnwrap(host as? CountingClassifier)
        let done = self.expectation(description: "verdict")
        var prediction: TinyLIDPrediction?
        DispatchQueue.global().async {
            prediction = lid.predict(TestResources.clip("ru.wav"), exact: false, host: classifier, accept: { _ in true })
            done.fulfill()
        }
        XCTAssertEqual(classifier.entered.wait(timeout: .now() + 30.0), .success)
        store.releaseLoadedModels()
        maker.holdsCalls = false
        classifier.release.signal()
        self.wait(for: [done], timeout: 30.0)
        XCTAssertEqual(prediction?.classifiedBy, "gpu")
        XCTAssertEqual(prediction?.scores["ru"] ?? 0.0, 0.9, accuracy: 1e-6)
        let again = try XCTUnwrap(self.languageModels(store).1 as? CountingClassifier)
        XCTAssertFalse(again === classifier)
        XCTAssertEqual(maker.made.count, 2)
    }

    /// A message's cold start: the pack loads beside tinylid, not behind it (on the iPhone-class MacBook Neo the pack's
    /// load waited for tinylid's and ended 37 ms after the verdict, 2026-12-04). tinylid's load is held here (the store
    /// queue's read of the locations) while the pack's, started at the tap, must still finish; the queue's ask then
    /// gets that load's models.
    func testAPackStartedAtTheTapLoadsBesideTinylid() throws {
        final class Gate: @unchecked Sendable {
            let lock = NSLock()
            var held = false
            let open = DispatchSemaphore(value: 0)
        }
        let gate = Gate()
        let locations = DictationModelStoreTests.embeddedLocations()
        let lines = LogLines()
        let store = DictationModelStore(locations: {
            // the first read off the main thread: tinylid's load on the store's queue
            gate.lock.lock()
            let hold = !Thread.isMainThread && !gate.held
            if hold {
                gate.held = true
            }
            gate.lock.unlock()
            if hold {
                _ = gate.open.wait(timeout: .now() + 20.0)
            }
            return locations
        }, log: lines.add)
        let pack = TestResources.pack("en-ru-uk")
        var reported: [URL] = []
        store.loaded = { url, _ in
            reported.append(url)
        }
        let lid = self.expectation(description: "tinylid")
        store.languageIdentifier { model in
            XCTAssertNotNil(model)
            lid.fulfill()
        }
        store.startLoading(pack)
        let deadline = Date(timeIntervalSinceNow: 10.0)
        while !lines.all.contains(where: { $0.hasPrefix("models: en-ru-uk loaded ahead in") }) && Date() < deadline {
            usleep(10_000)
        }
        XCTAssertTrue(lines.all.contains(where: { $0.hasPrefix("models: en-ru-uk loaded ahead in") }), "\(lines.all)")
        gate.open.signal()
        self.wait(for: [lid], timeout: 20.0)
        let models = try XCTUnwrap(self.load(store, pack))
        XCTAssertTrue(self.load(store, pack) === models)
        XCTAssertEqual(store.loadedPacks, [pack])
        XCTAssertEqual(reported, [TestResources.modelURL("en-ru-uk.tzf")], "reported once, as a load on the queue")
        XCTAssertTrue(lines.all.contains(where: { $0.contains("loaded en-ru-uk in") && $0.contains("ahead") }), "\(lines.all)")
    }

    /// At most one pack in memory: with a pack loaded, a tap doesn't load another beside it (the queue's ask lets the
    /// first go before loading the second, as before).
    func testNoPackLoadsAheadBesideALoadedOne() {
        let lines = LogLines()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), log: lines.add)
        XCTAssertNotNil(self.load(store, TestResources.pack("en-ru-uk")))
        store.startLoading(TestResources.pack("en-es-it-pt"))
        XCTAssertNotNil(self.load(store, TestResources.pack("en-es-it-pt")))
        XCTAssertFalse(lines.all.contains(where: { $0.contains("ahead") }), "\(lines.all)")
        XCTAssertEqual(store.loadedPacks, [TestResources.pack("en-es-it-pt")])
    }

    /// A tap that lands while the store's queue loads the same pack starts no second load beside it (one would never be
    /// taken: the queue's next ask finds the pack loaded, and the copy, ~46 MB, would wait for the idle release).
    func testATapDuringTheQueuesLoadOfThePackStartsNoSecondOne() {
        let lines = LogLines()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), log: lines.add)
        let pack = TestResources.pack("en-ru-uk")
        store.willLoad = { _ in
            store.startLoading(pack)
        }
        let models = self.load(store, pack)
        XCTAssertNotNil(models)
        let deadline = Date(timeIntervalSinceNow: 2.0)
        while !lines.all.contains(where: { $0.contains("loaded ahead") }) && Date() < deadline {
            usleep(20_000)
        }
        XCTAssertFalse(lines.all.contains(where: { $0.contains("loaded ahead") }), "\(lines.all)")
        XCTAssertTrue(self.load(store, pack) === models)
    }

    /// A load started at the tap and never asked for goes with the release.
    func testAReleaseDropsAPackLoadedAhead() {
        let lines = LogLines()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), log: lines.add)
        let pack = TestResources.pack("en-ru-uk")
        store.startLoading(pack)
        store.releaseLoadedModels()
        XCTAssertNotNil(self.load(store, pack))
        XCTAssertFalse(lines.all.contains(where: { $0.contains("loaded en-ru-uk in") && $0.contains("ahead") }), "\(lines.all)")
    }

    /// The GPU's parts are made at the tap from the files alone (`startHostBuilds`), so their builds run beside the
    /// models' loads rather than after them, and the models' asks later get the same ones.
    func testTheHostPartsAreMadeAtTheTapFromTheFiles() throws {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let classifiers = CountingClassifierMaker(answer: { _ in nil })
        let encoders = CountingEncoderMaker()
        store.languageClassifierMaker = classifiers.make
        store.hostEncoderMaker = encoders.make
        let pack = TestResources.pack("en-ru-uk")
        store.startHostBuilds(pack: pack)
        XCTAssertEqual(classifiers.made.count, 1, "made at once, not after tinylid's load")
        XCTAssertEqual(encoders.made.count, 1, "made at once, not after the pack's load")
        XCTAssertEqual(classifiers.made.first?.url, TestResources.tinylidModelURL)
        XCTAssertEqual(encoders.made.first?.url, TestResources.modelURL("en-ru-uk.tzf"))
        XCTAssertTrue(self.languageModels(store).1 === classifiers.made.first)
        XCTAssertTrue(self.loadWithEncoder(store, pack).1 === encoders.made.first)
        XCTAssertEqual(classifiers.made.count, 1)
        XCTAssertEqual(encoders.made.count, 1)
        // let go with the models, as before
        store.releaseLoadedModels()
        XCTAssertFalse(self.languageModels(store).1 === classifiers.made.first)
        XCTAssertFalse(self.loadWithEncoder(store, pack).1 === encoders.made.first)
        XCTAssertEqual(classifiers.made.count, 2)
        XCTAssertEqual(encoders.made.count, 2)
    }

    /// Made at the tap for a file that is then replaced: the models' asks make the new file's own.
    func testAHostPartMadeAtTheTapForAnOldFileIsNotUsed() throws {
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
        let encoders = CountingEncoderMaker()
        store.hostEncoderMaker = encoders.make
        store.startHostBuilds(pack: pack)
        let folder = GzipTestHelper.temporaryFolder()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("9-en-ru-uk.tzf")
        try FileManager.default.copyItem(at: TestResources.modelURL("en-ru-uk.tzf"), to: copy)
        box.lock.lock()
        box.locations.packs[pack] = copy
        box.lock.unlock()
        let encoder = try XCTUnwrap(self.loadWithEncoder(store, pack).1 as? CountingEncoder)
        XCTAssertEqual(encoder.url, copy)
        XCTAssertEqual(encoders.made.count, 2)
    }

    func testNoMakerNoEncoder() {
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        let (models, encoder) = self.loadWithEncoder(store, TestResources.pack("en-ru-uk"))
        XCTAssertNotNil(models)
        XCTAssertNil(encoder)
    }

    /// The stop's full-context pass of a dictation takes the pack's encoder when asked to, and its words are the
    /// same with one that always declines.
    func testTheStopsPassUsesThePacksEncoder() throws {
        let maker = CountingEncoderMaker()
        let lines = LogLines()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), log: lines.add)
        store.hostEncoderMaker = maker.make
        let pack = TestResources.pack("en-ru-uk")
        let clip = TestResources.clip("ru-long.wav")
        let plain = try XCTUnwrap(DictationFilePass.run(pack: pack, languages: ["ru"], samples: clip, store: store, beam: 4, isCancelled: { false }))
        XCTAssertEqual(maker.made.count, 0, "not asked for")
        XCTAssertTrue(lines.all.contains("file pass: tinyasr's encoder (not asked)"), "\(lines.all)")
        let withEncoder = try XCTUnwrap(DictationFilePass.run(pack: pack, languages: ["ru"], samples: clip, store: store, beam: 4, encoder: .host, isCancelled: { false }))
        XCTAssertEqual(maker.made.count, 1)
        XCTAssertGreaterThan(maker.made[0].calls, 0)
        XCTAssertEqual(withEncoder.text, plain.text)
        XCTAssertTrue(lines.all.contains(where: { $0.hasPrefix("counting encoder:") }), "\(lines.all)")
    }

    /// A stop's pass cancelled after its first piece still logs its encoder's line.
    func testACancelledStopsPassLogsItsEncoderLine() throws {
        let maker = CountingEncoderMaker()
        let lines = LogLines()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations(), log: lines.add)
        store.hostEncoderMaker = maker.make
        var pieces = 0
        XCTAssertNil(DictationFilePass.run(pack: TestResources.pack("en-ru-uk"), languages: ["ru"], samples: TestResources.clip("ru-talk.wav"), store: store, beam: 4, encoder: .host, isCancelled: {
            pieces += 1
            return pieces > 1
        }))
        XCTAssertTrue(lines.all.contains(where: { $0.hasPrefix("counting encoder:") }), "\(lines.all)")
    }

    /// A live dictation (tinyasr's streaming session, the recognizer on a route) never asks for the encoder.
    func testTheLiveDictationNeverAsks() throws {
        let maker = CountingEncoderMaker()
        let store = DictationModelStore(locations: DictationModelStoreTests.embeddedLocations())
        store.hostEncoderMaker = maker.make
        let done = self.expectation(description: "completed")
        let callbacks = DictationRecognizerCallbacks(queue: DispatchQueue(label: "DictationModelStoreTests"), update: { _ in }, completed: {
            done.fulfill()
        }, failed: {}, languageChanged: { _ in }, consumed: { _ in })
        let made = self.expectation(description: "made")
        var recognizer: DictationRecognizing?
        TinyASRRecognizer.make(languages: ["ru"], pack: TestResources.pack("en-ru-uk"), store: store, beam: 4, callbacks: callbacks, completion: { result in
            if case let .success(value) = result {
                recognizer = value
            }
            made.fulfill()
        })
        self.wait(for: [made], timeout: 10.0)
        let live = try XCTUnwrap(recognizer)
        live.append(TestResources.clip("ru-long.wav"))
        live.finish()
        self.wait(for: [done], timeout: 60.0)
        XCTAssertEqual(maker.made.count, 0)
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
