import Foundation
import XCTest
import ChatInputDictationEngine

/// Scores scripted by call index and the window's speech seconds; records every call.
private final class FakeIdentifier: DictationLanguageIdentifying {
    private let lock = NSLock()
    private let scores: (Int, Double) -> [String: Double]
    private var _windows: [Double] = []

    init(_ scores: @escaping (_ call: Int, _ seconds: Double) -> [String: Double]) {
        self.scores = scores
    }

    var windows: [Double] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self._windows
    }

    func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void) {
        let seconds = Double(samples.count) / 16000.0
        self.lock.lock()
        let call = self._windows.count
        self._windows.append(seconds)
        self.lock.unlock()
        let result = self.scores(call, seconds)
        DispatchQueue.global().async {
            completion(result)
        }
    }
}

/// "`first` `second`", the first word over the first half of `seconds`, the second over the rest.
private func fakeTranscript(_ first: String, _ second: String, seconds: Double) -> DictationTranscript {
    return DictationTranscript(finalized: "\(first) \(second)", volatile: "", segments: [
        DictationTranscript.Segment(range: NSRange(location: 0, length: (first as NSString).length), start: 0.0, end: seconds * 0.5),
        DictationTranscript.Segment(range: NSRange(location: (first as NSString).length + 1, length: (second as NSString).length), start: seconds * 0.5, end: seconds)
    ])
}

/// Records what it is given; the test makes it answer. Called on the coordinator's queue.
private final class FakeRecognizer: DictationRecognizing {
    let route: SpeechRoute
    let callbacks: DictationRecognizerCallbacks
    var appends: [Int] = []
    var finishCalls = 0
    var cancelCalls = 0
    var completesOnFinish = true
    var answersFinish = true
    /// The first word of what it writes ("apple" for a stand-in).
    var word = "live"

    init(route: SpeechRoute, callbacks: DictationRecognizerCallbacks) {
        self.route = route
        self.callbacks = callbacks
    }

    var language: String {
        return self.route.firstLanguage
    }

    var totalAppended: Int {
        return self.appends.reduce(0, +)
    }

    func append(_ samples: [Float]) {
        self.appends.append(samples.count)
    }

    func finish() {
        self.finishCalls += 1
        if self.completesOnFinish {
            self.callbacks.queue.async {
                // Two words, timed over everything it was given (from its first sample).
                self.callbacks.update(fakeTranscript(self.word, self.route.firstLanguage, seconds: Double(self.totalAppended) / 16000.0))
                self.callbacks.completed()
            }
        }
    }

    func cancel() {
        self.cancelCalls += 1
    }
}

final class DictationCoordinatorTests: XCTestCase {
    private let queue = DispatchQueue(label: "DictationCoordinatorTests")
    private let enru = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    private let esitpt = TinyASRPack(name: "en-es-it-pt", languages: ["es", "it", "pt"])

    private var made: [FakeRecognizer] = []
    private var makeRoutes: [SpeechRoute] = []
    /// Identifier calls when each make was asked.
    private var callsAtMake: [Int] = []
    private var makeEvents: [String] = []
    private var holdMakes = false
    /// Routes (by their first language) whose make fails.
    private var failingRoutes: Set<String> = []
    /// System routes (by language) whose recognizer can't be made (`.unavailable`: no model for it on the device).
    private var failingSystemRoutes: Set<String> = []
    /// System routes whose recognizer isn't made for now (`.unavailableNow`: Apple's analyzer didn't start, no audio
    /// format).
    private var transientlyFailingSystemRoutes: Set<String> = []
    /// System routes (by language) whose making never answers until the test releases it (`heldMakes`).
    private var heldSystemRoutes: Set<String> = []
    /// The stop's file pass answers only when the test releases it (`heldFilePasses`); its cancels are counted.
    private var holdFilePasses = false
    private var heldFilePasses: [() -> Void] = []
    private var fileCancels = 0
    /// What the coordinator asked iOS to install (`speechAnalyzerModelWanted`).
    private var wantedModels: [String] = []
    /// System routes (by language) whose Apple recognizer the coordinator reported not made (`speechAnalyzerNotMade`).
    private var notMade: [String] = []
    /// Why each of `notMade` wasn't made: a definite failure or the make limit.
    private var notMadeMisses: [SpeechAnalyzerMiss] = []
    private var heldMakes: [() -> Void] = []
    private var answersFinish = true
    private var completesOnFinish = true
    private var fileRoutes: [(SpeechRoute, Int)] = []
    /// The stop's file pass writes nothing (its pack isn't on the device: the app's pass gives nil then).
    private var fileWritesNothing = false
    private var routes: [SpeechRoute] = []
    private var confirmed: [String] = []
    private var finished: [String] = []
    private var finishedTranscripts: [DictationTranscript] = []
    private var failures: [DictationFailure] = []
    private var logs: [String] = []
    private var identifier: FakeIdentifier?
    /// Packs (by name) that download: their maker says so and holds the make (`heldMakes`) until the test releases it.
    private var downloading: Set<String> = []
    /// Stand-ins asked for (by language), those made, and the coordinator's `standInChanged`.
    private var standInLanguages: [String] = []
    private var standIns: [FakeRecognizer] = []
    private var standInEvents: [DictationCoordinator.StandInState] = []
    /// How often the coordinator read the languages ruled out for a stand-in (`Configuration.standInsRuledOut`).
    private var ruledOutReads = 0
    /// The stand-in maker refuses (no permission, no on-device model).
    private var refusesStandIn = false
    private var holdStandIns = false
    private var heldStandIns: [() -> Void] = []
    private var standInsComplete = true
    private var transcripts: [String] = []
    /// The texts published as one replacement (`replacesText`: the stand-in's giving way to the pack's).
    private var replacements: [String] = []

    private func makeCoordinator(candidates: [String], identifier: FakeIdentifier?, system: Set<String> = ["de", "ar"], otherFallback: String? = nil, noAnswerTimeout: Double = 0.2, standIn: Bool = false, standInsRuledOut: Set<String> = [], identifiedLanguages: Set<String>? = nil, systemMakeTimeout: Double = 3.0, standInMakeTimeout: Double = 3.0, speechAnalyzer: SpeechAnalyzerLanguages? = nil) -> DictationCoordinator {
        self.identifier = identifier
        let routing = SpeechRouting(packs: [self.enru, self.esitpt], downloaded: [], candidates: candidates, systemLanguages: system, siblingRule: true)
        var configuration = DictationCoordinator.Configuration(candidates: candidates, routing: routing, otherFallback: otherFallback)
        configuration.noAnswerTimeout = noAnswerTimeout
        configuration.speechAnalyzer = speechAnalyzer
        configuration.identifiedLanguages = identifiedLanguages
        configuration.systemMakeTimeout = systemMakeTimeout
        configuration.standInMakeTimeout = standInMakeTimeout
        configuration.standInsRuledOut = { [unowned self] in
            self.ruledOutReads += 1
            return standInsRuledOut
        }
        let makeStandIn: DictationStandInMaker? = standIn ? { [unowned self] language, callbacks, completion in
            self.standInLanguages.append(language)
            let refuses = self.refusesStandIn
            let make = { [unowned self] in
                if refuses {
                    completion(nil)
                    return
                }
                // Apple's: given up on after the no-answer timeout.
                let recognizer = FakeRecognizer(route: .system(language), callbacks: callbacks)
                recognizer.word = "apple"
                recognizer.answersFinish = false
                recognizer.completesOnFinish = self.standInsComplete
                self.standIns.append(recognizer)
                completion(recognizer)
            }
            if self.holdStandIns {
                self.heldStandIns.append(make)
            } else {
                self.queue.async(execute: make)
            }
        } : nil
        let coordinator = DictationCoordinator(configuration: configuration, identifier: identifier, makeRecognizer: { [unowned self] route, callbacks, downloading, completion in
            self.makeRoutes.append(route)
            self.callsAtMake.append(self.identifier?.windows.count ?? 0)
            let name = route.languages.joined(separator: ",")
            self.makeEvents.append("make \(name)")
            var failing = self.failingRoutes.contains(route.firstLanguage)
            var failsForNow = false
            var isHeld = self.holdMakes
            if case let .system(language) = route {
                failing = failing || self.failingSystemRoutes.contains(language)
                failsForNow = self.transientlyFailingSystemRoutes.contains(language)
                isHeld = isHeld || self.heldSystemRoutes.contains(language)
            }
            var isDownloading = false
            if case let .pack(pack, _) = route {
                isDownloading = self.downloading.contains(pack.name)
            }
            let make = { [unowned self] in
                if failsForNow {
                    completion(.failure(.unavailableNow))
                    return
                }
                if failing {
                    completion(.failure(.unavailable))
                    return
                }
                let recognizer = FakeRecognizer(route: route, callbacks: callbacks)
                recognizer.answersFinish = self.answersFinish
                recognizer.completesOnFinish = self.completesOnFinish
                self.made.append(recognizer)
                completion(.success(recognizer))
            }
            if isDownloading {
                downloading()
            }
            if isHeld || isDownloading {
                self.heldMakes.append(make)
            } else {
                self.queue.async(execute: make)
            }
            return { [unowned self] in
                self.makeEvents.append("cancel \(name)")
            }
        }, transcribeFile: { [unowned self] route, samples, completion in
            self.fileRoutes.append((route, samples.count))
            let writesNothing = self.fileWritesNothing
            let pass = {
                completion(writesNothing ? nil : fakeTranscript("file", route.firstLanguage, seconds: Double(samples.count) / 16000.0))
            }
            if self.holdFilePasses {
                self.heldFilePasses.append(pass)
            } else {
                DispatchQueue.global().async(execute: pass)
            }
            return { [unowned self] in
                self.fileCancels += 1
            }
        }, makeStandIn: makeStandIn, queue: self.queue)
        coordinator.standInChanged = { [unowned self] value in
            self.standInEvents.append(value)
        }
        coordinator.transcriptUpdated = { [unowned self] transcript, replacesText in
            self.transcripts.append(transcript.text)
            if replacesText {
                self.replacements.append(transcript.text)
            }
        }
        coordinator.routeChanged = { [unowned self] route in
            self.routes.append(route)
        }
        coordinator.languageConfirmed = { [unowned self] language in
            self.confirmed.append(language)
        }
        coordinator.speechAnalyzerModelWanted = { [unowned self] language in
            self.wantedModels.append(language)
        }
        coordinator.speechAnalyzerNotMade = { [unowned self] language, miss in
            self.notMade.append(language)
            self.notMadeMisses.append(miss)
        }
        coordinator.finished = { [unowned self] transcript in
            self.finished.append(transcript.text)
            self.finishedTranscripts.append(transcript)
        }
        coordinator.failed = { [unowned self] failure in
            self.failures.append(failure)
        }
        coordinator.log = { [unowned self] line in
            self.logs.append(line)
        }
        return coordinator
    }

    /// Speech as the trim sees it: 270 ms of a -17 dBFS sine, 90 ms of silence (merged by the margins).
    private static func speech(_ seconds: Double) -> [Float] {
        let count = Int(seconds * 16000.0)
        return (0 ..< count).map { index in
            index % 5760 < 4320 ? Float(0.2 * sin(Double(index) * 2.0 * Double.pi * 440.0 / 16000.0)) : 0.0
        }
    }

    private static func silence(_ seconds: Double) -> [Float] {
        return [Float](repeating: 0.0, count: Int(seconds * 16000.0))
    }

    /// Feeds `samples` in 100 ms chunks, letting each verdict in flight answer.
    private func feed(_ coordinator: DictationCoordinator, _ samples: [Float]) {
        var offset = 0
        while offset < samples.count {
            let end = min(offset + 1600, samples.count)
            let chunk = Array(samples[offset ..< end])
            self.queue.sync {
                coordinator.append(chunk)
            }
            self.settle(coordinator)
            offset = end
        }
    }

    private func settle(_ coordinator: DictationCoordinator) {
        let deadline = CFAbsoluteTimeGetCurrent() + 5.0
        while self.queue.sync(execute: { coordinator.isIdentifying }) && CFAbsoluteTimeGetCurrent() < deadline {
            usleep(1000)
        }
        self.queue.sync {
        }
    }

    private func waitUntil(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = CFAbsoluteTimeGetCurrent() + 5.0
        while !self.queue.sync(execute: condition) && CFAbsoluteTimeGetCurrent() < deadline {
            usleep(1000)
        }
        XCTAssertTrue(self.queue.sync(execute: condition), "condition not met in 5 s", file: file, line: line)
    }

    private func assertWindows(_ actual: [Double], _ expected: [Double], file: StaticString = #filePath, line: UInt = #line) {
        guard actual.count == expected.count, zip(actual, expected).allSatisfy({ abs($0 - $1) <= 0.35 }) else {
            XCTFail("windows \(actual), expected \(expected)", file: file, line: line)
            return
        }
    }

    private static let unsure: [String: Double] = ["en": 0.4, "ru": 0.35, "es": 0.25]

    func testRecognizerStartsBeforeAnyVerdict() {
        let identifier = FakeIdentifier { _, _ in DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(0.1))
        self.waitUntil { !self.made.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(identifier.windows, [])
        XCTAssertEqual(self.queue.sync { coordinator.route }, .pack(self.enru, languages: ["en", "ru"]))
    }

    func testVerdictsAtThePointsAndAfterPauses() {
        let identifier = FakeIdentifier { _, _ in DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0) + DictationCoordinatorTests.silence(1.5) + DictationCoordinatorTests.speech(9.0))
        // 1, 2, the pause after 3 s of speech (its margin included), 5, 10.
        self.assertWindows(identifier.windows, [1.0, 2.0, 3.2, 5.0, 10.0])
        XCTAssertEqual(self.makeRoutes.count, 1)
    }

    func testSureLanguageOnAnotherRouteReplaysTheCapture() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.confirmed, ["es"])
        let replacement = self.made[1]
        XCTAssertTrue(replacement.appends.allSatisfy { $0 <= 5120 }, "\(replacement.appends)")
        XCTAssertEqual(self.queue.sync { replacement.totalAppended }, 48000)
        XCTAssertEqual(self.made[0].cancelCalls, 1)
    }

    func testSureLanguageOnTheSameRouteOnlyConfirms() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        XCTAssertEqual(self.makeRoutes.count, 1)
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.routes, [])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
    }

    /// The guide's no-flip-flop: after a sure Ukrainian, Russian needs 0.80.
    func testSwitchingBackNeedsEightyPercent() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["uk": 0.78, "ru": 0.22]
            case 2:
                return ["ru": 0.70, "uk": 0.30]
            case 3:
                return ["ru": 0.79, "uk": 0.21]
            case 4:
                return ["ru": 0.82, "uk": 0.18]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(6.0) + DictationCoordinatorTests.silence(1.5) + DictationCoordinatorTests.speech(5.0))
        XCTAssertEqual(identifier.windows.count, 5, "\(identifier.windows)")
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.enru, languages: ["uk"]), .pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.callsAtMake, [0, 2, 5])
        XCTAssertEqual(self.confirmed, ["uk", "ru"])
    }

    /// Review Focus 2: the first pack is still downloading when tinylid is sure of another route.
    func testSwitchDuringDownloadReplaysTheWholeCapture() {
        self.holdMakes = true
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.makeEvents, ["make en,ru", "make es", "cancel en,ru"])
        let held = self.heldMakes
        self.queue.sync {
            held[1]()
            held[0]()
        }
        self.waitUntil { self.made.count == 2 }
        // The cancelled make's recognizer is dropped; the new one has everything.
        let replacement = self.made.first(where: { $0.route == .pack(self.esitpt, languages: ["es"]) })
        XCTAssertEqual(self.queue.sync { replacement?.totalAppended }, 40000)
        XCTAssertEqual(self.made.first(where: { $0.route == .pack(self.enru, languages: ["en", "ru"]) })?.cancelCalls, 1)
    }

    /// Review I5: offline, tinylid is sure of `es` but its pack can't be had; the dictation goes back to the route that
    /// worked, with the whole capture, instead of failing.
    func testAFailedSwitchGoesBackToTheWorkingRoute() {
        self.failingRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"]), .pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.queue.sync { self.made[1].totalAppended }, 48000)
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.failures, [])
    }

    func testStopWithoutConfirmationRunsTheFilePass() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.65, "en": 0.35] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        XCTAssertEqual(identifier.windows.count, 2)
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.count, 1)
        XCTAssertEqual(self.fileRoutes.first?.0, .pack(self.esitpt, languages: ["es"]))
        XCTAssertEqual(self.fileRoutes.first?.1, 48000)
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.made.first?.finishCalls, 1)
    }

    func testStopOnTheSameRouteSkipsTheFilePass() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["ru": 0.7, "en": 0.3] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live en"])
    }

    /// The words' times (`DictationTranscript.segments`) reach the finished transcript.
    func testTheFinishedTranscriptKeepsTheWordTimes() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["ru": 0.7, "en": 0.3] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finishedTranscripts.first, fakeTranscript("live", "en", seconds: 3.0))
    }

    /// A recognizer that replaces another is given the capture from its first sample: its words' times are the
    /// recording's, not counted from the switch.
    func testAReplayedSwitchKeepsTheCapturesTimeBase() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.waitUntil { self.made.count == 2 }
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.finishedTranscripts.first, fakeTranscript("live", "es", seconds: 4.0))
    }

    /// The stop's file pass over the capture: its words' times are the result's.
    func testTheFilePassKeepsItsWordTimes() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.65, "en": 0.35] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finishedTranscripts.first, fakeTranscript("file", "es", seconds: 3.0))
    }

    func testAutoDetectOffNeverIdentifies() {
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil)
        self.feed(coordinator, DictationCoordinatorTests.speech(6.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["ru", "en"])])
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live ru"])
    }

    // MARK: - `other` (the user's words, 2026-11-18): only on top, it counts for the session's fallback language

    // "When the language detected is 'other', we should use the keyboard language (if available), then system language":
    // `other` as tinylid's top class stands for the fallback, at its own probability and the usual bars; never summed
    // into anything, and a confirmation it makes isn't reported for the next dictation (fix pass 3, after the review of
    // stand-in fix pass 2).

    /// A sure `other` confirms the fallback for this dictation (on the route already: no switch), but isn't reported:
    /// the next dictation remembers only a language tinylid was sure of in the user's speech. The stop still runs its
    /// last verdict (item 0 of the flag pass: an `other` confirmation is a guess); here it finds nothing new.
    func testASureOtherConfirmsTheFallbackWithoutReportingIt() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        XCTAssertTrue(self.logs.contains(where: { $0.contains("other 0.90, en 0.10 → ru, sure") }), "\(self.logs)")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live en"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// A sure `other` whose fallback another pack writes switches to it, unreported.
    func testASureOtherSwitchesToAFallbackOnAnotherRoute() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "es")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "es")
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
    }

    /// The review of fix pass 3, finding 6: with the flag off, the rules for a language tinylid has no class for never
    /// apply, whatever tinylid model the server ships. Every route's language is then a pack's, all of which v12 names,
    /// but a later model without one of them (here Spanish, the dictation's) would otherwise read a sure `other` as the
    /// dictation staying in Spanish. Flag off it follows the keyboard rule, as with v12: the fallback, English.
    func testWithTheFlagOffAnUnnamedPackLanguageGetsNoRulesOfItsOwn() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "en": 0.05, "uk": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: identifier, otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes.subtracting(["es"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.makeRoutes.count == 2 }
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "en")
        // English on the pack it is on (every pack writes English), as with v12; before the guard it stayed in Spanish.
        XCTAssertEqual(self.makeRoutes, [.pack(self.esitpt, languages: ["es"]), .pack(self.esitpt, languages: ["en"])])
        XCTAssertEqual(self.confirmed, [])
    }

    /// A real language on top with `other` second: as with no fallback (ru at 0.70 is under the 2–5 s bar, sure only if
    /// other's 0.25 were added).
    func testARealLanguageOnTopIgnoresOther() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.7, "other": 0.25, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.confirmed, [])
        XCTAssertNil(self.queue.sync { coordinator.confirmedLanguage })
        XCTAssertTrue(self.logs.contains(where: { $0.contains("ru 0.70, other 0.25, en 0.05,") }), "\(self.logs)")
    }

    /// `other` on top with the fallback a class too: the fallback at other's probability, not the sum (0.5, unsure;
    /// 0.9 together).
    func testOtherIsNeverSummedWithTheFallbacksOwnClass() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.5, "ru": 0.4, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.confirmed, [])
        XCTAssertNil(self.queue.sync { coordinator.confirmedLanguage })
    }

    /// A confirmation from `other` sets no switch bar: a real language then switches at the usual bar (es at 0.78 after
    /// 5 s, under 0.80).
    func testARealLanguageLeavesAnOtherConfirmationAtTheUsualBar() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["es": 0.78, "en": 0.22]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(5.5))
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.confirmed, ["es"])
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "es")
    }

    /// The fallback confirmed by `other`, then tinylid sure of that language itself: now it is reported.
    func testARealVerdictOfTheFallbackIsReportedAfterAnOtherConfirmation() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["ru": 0.8, "en": 0.2]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.confirmed, [])
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.makeRoutes.count, 1)
    }

    /// A language confirmed for real stays so when `other` then stands for it: leaving it still takes the switch bar
    /// (uk at 0.78 after 5 s, sure at either of its bars, stays under 0.80).
    func testOtherOnTheConfirmedLanguageKeepsTheSwitchBar() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["ru": 0.9, "en": 0.1]
            case 2:
                return ["other": 0.9, "en": 0.1]
            case 3:
                return ["uk": 0.78, "ru": 0.22]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0) + DictationCoordinatorTests.silence(1.5) + DictationCoordinatorTests.speech(2.0))
        XCTAssertEqual(identifier.windows.count, 4, "\(identifier.windows)")
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.makeRoutes.count, 1)
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
    }

    /// A switch that can't be made goes back to the confirmation before it: one `other` made is restored unreported.
    func testAFailedSwitchRestoresAnOtherConfirmationUnreported() {
        self.failingRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["es": 0.9, "en": 0.1]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(5.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"]), .pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.confirmed, ["es"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
    }

    /// No fallback (no keyboard or system language a pack writes): `other` counts for nothing, as before.
    func testOtherWithoutAFallbackCountsForNothing() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.routes, [])
        XCTAssertTrue(self.logs.contains(where: { $0.contains("other 0.90") }), "\(self.logs)")
    }

    /// The stop's verdict reads `other` the same way when nothing else is heard: on top and sure at the stop's bar, with
    /// no real class at `routeAmong`'s floor, the fallback, here on another pack, gets the full-context pass.
    func testTheStopsVerdictCountsOtherOnTopForTheFallback() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "en": 0.05, "ru": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "es")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// The stop's verdict with a real language on top ignores `other` (the review's scenario A: Spanish 0.45, other 0.35,
    /// English 0.20, an English keyboard): Spanish's pack, Spanish first, as with no fallback; summed, English would have
    /// led and the pass would have written the Spanish as English.
    func testTheStopsVerdictWithARealLanguageOnTopIgnoresOther() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.45, "other": 0.35, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "en")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es", "en"])])
        XCTAssertEqual(self.finished, ["file es"])
    }

    /// `other` on top but under the stop's bar: `routeAmong` takes the real languages only (`other` is a catch-all and
    /// counts for no language there), as with no fallback.
    func testTheStopsRouteAmongNeverCountsOther() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.5, "es": 0.3, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es", "en"])])
        XCTAssertEqual(self.finished, ["file es"])
    }

    // MARK: - The stop after `other` (item 0 of the flag pass, and the review of fix pass 3)

    /// The review's I1: `other` on top at the stop, sure at 0.60, but a real class at `routeAmong`'s floor. `other` means
    /// tinylid can't name the language, and `routeAmong` naming a pack language means it can: that route, not the
    /// fallback's (pt.wav cut at 2.1 s reads other 0.66, pt 0.12).
    func testTheStopsVerdictTriesRouteAmongBeforeTheFallback() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.7, "pt": 0.2, "en": 0.05, "ru": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        // `routeAmong` keeps the current route's first language when the pack writes it (English is in every pack).
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["pt", "en"])])
        XCTAssertEqual(self.finished, ["file pt"])
        // From `routeAmong`: not reported.
        XCTAssertEqual(self.confirmed, [])
    }

    /// Item 0 (the coordinator's call): a dictation whose only confirmation came from `other` (a short Portuguese phrase
    /// heard as `other` at 2 s, with a Russian keyboard) still gets the stop's verdict on all its speech, which finds
    /// Portuguese: the full-context pass writes it. Portuguese at 0.70 after 2.5 s is sure at the stop's 0.60 but not at
    /// the live bar (0.75), so it isn't remembered (the review of Force SpeechAnalyzer overturned ruling (c), which
    /// remembered it); the dictation's language is the pass's.
    func testAStopAfterOnlyAnOtherConfirmationStillRunsTheLastVerdict() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "pt": 0.05, "en": 0.05]
            case 2:
                return ["pt": 0.7, "other": 0.2, "en": 0.1]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["pt"])])
        XCTAssertEqual(self.finished, ["file pt"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.queue.sync { coordinator.language }, "pt")
    }

    /// The review's (b) and (c): after an `other` confirmation, `routeAmong` at the stop names another pack; its pass
    /// moves the route, and the language with it (not the fallback any more), unreported (it was never sure).
    func testAPassFromRouteAmongAfterAnOtherConfirmationMovesTheLanguageUnreported() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["other": 0.6, "es": 0.3, "en": 0.1]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es", "en"])])
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.queue.sync { coordinator.language }, "es")
    }

    /// After an `other` confirmation the stop moves only to a real language: `other` on top again with nothing at the
    /// floor leaves the dictation where it is (the fallback's route), with no pass and nothing reported.
    func testAStopAfterAnOtherConfirmationStaysWhenOnlyOtherIsHeard() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["other": 0.9, "uz": 0.05, "en": 0.05]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "es")
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live es"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.queue.sync { coordinator.language }, "es")
    }

    /// The review's (a), and a stand-in started from an `other` confirmation: Apple writes the fallback while its pack
    /// downloads; at the stop its text is final, then the last verdict names Spanish, whose pass can't run (its pack isn't
    /// on the device: nil). The live text, Apple's, stays.
    func testAPassAfterAStandInThatWritesNothingKeepsTheStandInsText() {
        self.downloading = [self.enru.name]
        self.fileWritesNothing = true
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["es": 0.7, "en": 0.3]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru", standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.standInLanguages, ["ru"])
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.finished, ["apple ru"])
    }

    /// The review's M1: a real confirmation (ru) replaced by an `other` one (es, another pack: a switch at 0.80,
    /// unreported) keeps ru's switch bar: uk at 0.78 after 5 s, sure at the usual 0.60, stays under 0.80.
    func testAnOtherConfirmationAfterARealOneKeepsItsSwitchBar() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 0:
                return ["ru": 0.9, "en": 0.1]
            case 1:
                return ["other": 0.9, "en": 0.1]
            case 2:
                return ["uk": 0.78, "ru": 0.22]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "es")
        self.feed(coordinator, DictationCoordinatorTests.speech(5.5))
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "es")
    }

    func testNoStartingRouteFails() {
        let coordinator = self.makeCoordinator(candidates: ["de"], identifier: nil, system: [])
        self.feed(coordinator, DictationCoordinatorTests.speech(0.2))
        XCTAssertEqual(self.failures, [.unavailable])
        XCTAssertEqual(self.makeRoutes, [])
    }

    /// A system recognizer may never answer after silence: it is given up on after the no-answer timeout.
    func testASystemRecognizerThatDoesNotAnswerIsGivenUpOn() {
        self.answersFinish = false
        self.completesOnFinish = false
        let coordinator = self.makeCoordinator(candidates: ["de"], identifier: nil, system: ["de"], noAnswerTimeout: 0.2)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("de")])
        XCTAssertEqual(self.made.first?.cancelCalls, 1)
    }

    /// tinyasr always answers: it is waited for however long its backlog takes.
    func testFinishWaitsForARecognizerThatAlwaysAnswers() {
        self.completesOnFinish = false
        let coordinator = self.makeCoordinator(candidates: ["en"], identifier: nil, noAnswerTimeout: 0.05)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        usleep(300000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        let recognizer = self.made[0]
        self.queue.sync {
            recognizer.callbacks.update(DictationTranscript(finalized: "late", volatile: ""))
            recognizer.callbacks.completed()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["late"])
    }

    func testCancelStopsEverything() {
        let identifier = FakeIdentifier { _, _ in DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.cancel()
        }
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(self.made.first?.cancelCalls, 1)
        XCTAssertEqual(self.finished, [])
        XCTAssertEqual(identifier.windows.count, 1)
    }

    // MARK: - Apple's stand-in while a pack downloads (the user's decisions, 2026-11-18)

    /// Before tinylid is sure, a pack that downloads is waited for, as before.
    func testNoStandInBeforeASureVerdict() {
        self.downloading = [self.enru.name]
        let identifier = FakeIdentifier { _, _ in DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.standInLanguages, [])
        XCTAssertEqual(self.standInEvents, [])
        XCTAssertFalse(self.queue.sync { coordinator.isStandingIn })
    }

    /// A sure verdict that confirms the starting route while its pack downloads: Apple writes the confirmed language,
    /// from the capture's first sample, then live.
    func testASureVerdictOnTheDownloadingRouteStandsIn() {
        self.downloading = [self.enru.name]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.standInLanguages, ["ru"])
        XCTAssertEqual(self.standInEvents, [.asking, .writing])
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        let standIn = self.standIns[0]
        XCTAssertTrue(standIn.appends.allSatisfy { $0 <= 5120 }, "\(standIn.appends)")
        self.feed(coordinator, DictationCoordinatorTests.speech(0.5))
        XCTAssertEqual(self.queue.sync { standIn.totalAppended }, 48000)
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words", volatile: ""))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words")
        XCTAssertTrue(self.queue.sync { coordinator.isStandingIn })
    }

    /// No identifier (Auto-Detect off, or a picked language): the language is known from the start.
    func testAFixedLanguageStandsInAtOnce() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(0.3))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.standInLanguages, ["es"])
        XCTAssertEqual(self.makeRoutes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.queue.sync { self.standIns[0].totalAppended }, 4800)
    }

    /// The stand-in has written "apple words three" over 2 s of capture, and the pack arrives (its make released).
    private func handOver(_ coordinator: DictationCoordinator) -> (standIn: FakeRecognizer, tinyASR: FakeRecognizer) {
        self.feed(coordinator, DictationCoordinatorTests.speech(2.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words three", volatile: ""))
        }
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { self.made.count == 1 }
        return (standIn, self.made[0])
    }

    /// One word timed `start`...`end` (seconds from the capture's first sample).
    private static func word(_ text: String, _ start: Double, _ end: Double) -> DictationTranscript {
        return DictationTranscript(finalized: text, volatile: "", segments: [DictationTranscript.Segment(range: NSRange(location: 0, length: (text as NSString).length), start: start, end: end)])
    }

    /// The pack arrives after the stand-in has written: tinyasr hears the whole capture, as a switch does, while the
    /// stand-in goes on writing (the user's call: the hand-over must not show). Both hear the live audio meanwhile, and
    /// tinyasr's text, still behind the stand-in's, isn't shown.
    func testTheHandOverReplaysTheWholeCaptureWhileTheStandInWritesOn() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        XCTAssertEqual(self.standInEvents, [.asking, .writing])
        XCTAssertTrue(self.queue.sync { coordinator.isStandingIn })
        XCTAssertTrue(tinyASR.appends.allSatisfy { $0 <= 5120 }, "\(tinyASR.appends)")
        XCTAssertEqual(self.queue.sync { tinyASR.totalAppended }, 32000)
        self.queue.sync {
            // Two words to the stand-in's three, the last ending at 1.5 s of the 2 s it was given: behind.
            tinyASR.callbacks.update(fakeTranscript("ours", "too", seconds: 1.5))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(self.queue.sync { standIn.totalAppended }, 48000)
        XCTAssertEqual(self.queue.sync { tinyASR.totalAppended }, 48000)
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words three four", volatile: ""))
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno dos tres", volatile: ""))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three four")
        XCTAssertFalse(self.queue.sync { self.transcripts.contains("ours too") || self.transcripts.contains("uno dos tres") })
        XCTAssertEqual(self.replacements, [])
        XCTAssertEqual(self.finished, [])
    }

    /// tinyasr has as many words as the stand-in shows: its text replaces the stand-in's in one piece, the stand-in
    /// goes, and from then on tinyasr writes alone (Apple's late updates no longer count).
    func testTheSwapComesInOnePieceWhenTinyASRHasAsManyWords() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 1.0))
        }
        XCTAssertEqual(self.replacements, [])
        self.queue.sync {
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno dos tres", volatile: ""))
        }
        XCTAssertEqual(self.replacements, ["uno dos tres"])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "uno dos tres")
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 1)
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .none])
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(self.queue.sync { standIn.totalAppended }, 32000)
        XCTAssertEqual(self.queue.sync { tinyASR.totalAppended }, 48000)
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple late", volatile: ""))
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno dos tres cuatro", volatile: ""))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "uno dos tres cuatro")
        XCTAssertFalse(self.queue.sync { self.transcripts.contains("apple late") })
        XCTAssertEqual(self.replacements, ["uno dos tres"])
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
        XCTAssertEqual(standIn.finishCalls, 0)
        XCTAssertEqual(tinyASR.finishCalls, 1)
    }

    /// tinyasr has heard the capture up to the hand-over (its last word ends there, all of it consumed), but the person
    /// went on speaking meanwhile and it hasn't heard that yet: no swap, which would shorten the text shown.
    func testNoSwapWhileTinyASRIsAtTheHandOverButBehindTheLiveAudio() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        // 2 s more of speech during the replay: 64000 samples now, the hand-over at 32000.
        self.feed(coordinator, DictationCoordinatorTests.speech(2.0))
        self.queue.sync {
            tinyASR.callbacks.update(DictationCoordinatorTests.word("ours", 1.2, 2.0))
            tinyASR.callbacks.consumed?(32000)
        }
        XCTAssertEqual(self.replacements, [])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three")
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        XCTAssertEqual(self.standInEvents, [.asking, .writing])
        // Still over a second behind the live audio.
        self.queue.sync {
            tinyASR.callbacks.consumed?(64000 - 16000)
        }
        XCTAssertEqual(self.replacements, [])
    }

    /// Mid-speech, fewer words than the stand-in shows never swap, however little of the live audio tinyasr has left to
    /// hear: its text lags what it has heard, and the swap would shrink the text shown. As many words still swap.
    func testNoBacklogSwapMidSpeech() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        // 64000 samples, speaking to the end.
        self.feed(coordinator, DictationCoordinatorTests.speech(2.0))
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 3.4))
            tinyASR.callbacks.consumed?(64000 - 4000)
        }
        XCTAssertEqual(self.replacements, [])
        self.queue.sync {
            tinyASR.callbacks.consumed?(64000)
        }
        XCTAssertEqual(self.replacements, [])
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three")
        self.queue.sync {
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno dos tres", volatile: ""))
        }
        XCTAssertEqual(self.replacements, ["uno dos tres"])
    }

    /// Fewer words than the stand-in shows swap in a pause (the trim's silence after speech at least `catchUpPause`,
    /// 0.4 s) that tinyasr has heard into, with less than the allowance (1 s) of the live audio left to hear.
    func testTheBacklogSwapComesInAPauseTinyASRHasHeard() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        // Speech to 64000, then 0.3 s of silence: about 0.06 s past the trim's margin, no pause yet.
        self.feed(coordinator, DictationCoordinatorTests.speech(2.0))
        self.feed(coordinator, DictationCoordinatorTests.silence(0.3))
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 3.4))
            tinyASR.callbacks.consumed?(68800 - 1000)
        }
        XCTAssertEqual(self.replacements, [])
        // 0.5 s more (76800): a pause of about 0.57 s, but tinyasr has heard only to 0.75 s before the live end, not
        // into it.
        self.feed(coordinator, DictationCoordinatorTests.silence(0.5))
        self.queue.sync {
            tinyASR.callbacks.consumed?(76800 - 12000)
        }
        XCTAssertEqual(self.replacements, [])
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        self.queue.sync {
            tinyASR.callbacks.consumed?(76800 - 4000)
        }
        XCTAssertEqual(self.replacements, ["uno dos"])
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 1)
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .none])
    }

    /// A long silence after the hand-over: tinyasr's text doesn't change (no update, its last word stays far behind the
    /// live end), but it gets through the audio, and that alone swaps.
    func testALongSilenceAfterTheHandOverStillSwaps() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 1.8))
        }
        self.feed(coordinator, DictationCoordinatorTests.silence(5.0))
        self.queue.sync {
            tinyASR.callbacks.consumed?(32000)
        }
        XCTAssertEqual(self.replacements, [])
        self.queue.sync {
            tinyASR.callbacks.consumed?(112000)
        }
        XCTAssertEqual(self.replacements, ["uno dos"])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "uno dos")
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 1)
    }

    /// Heard to within the allowance in a pause but nothing written: not caught up (it may still be decoding); the
    /// stand-in's text stays until tinyasr writes, has as many words, or ends.
    func testABacklogUnderTheAllowanceWithNothingWrittenWaits() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        // A pause of about 0.78 s, all of it heard.
        self.feed(coordinator, DictationCoordinatorTests.silence(1.0))
        self.queue.sync {
            tinyASR.callbacks.consumed?(48000)
        }
        XCTAssertEqual(self.replacements, [])
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        self.queue.sync {
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno", volatile: ""))
        }
        XCTAssertEqual(self.replacements, ["uno"])
    }

    /// A stop during the catch-up with tinyasr's backlog at most `stopCatchUpAllowance` (1.5 s; here exactly) waits for
    /// tinyasr (it always answers its finish): not for the stand-in's no-answer timeout, nor for the stand-in's end. Its
    /// final text then replaces the stand-in's in one piece, before the end.
    func testAStopDuringTheCatchUpWaitsForTinyASRAndShowsItsText() {
        self.downloading = [self.esitpt.name]
        self.completesOnFinish = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, noAnswerTimeout: 0.2, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.update(DictationCoordinatorTests.word("uno", 0.0, 0.5))
            tinyASR.callbacks.consumed?(32000 - 24000)
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { tinyASR.finishCalls }, 1)
        XCTAssertEqual(self.queue.sync { standIn.finishCalls }, 0)
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 1)
        self.queue.sync {
            standIn.callbacks.completed()
        }
        usleep(500000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three")
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 1.0))
            tinyASR.callbacks.completed()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.replacements, ["uno dos"])
        XCTAssertEqual(self.finished, ["uno dos"])
        XCTAssertEqual(self.failures, [])
    }

    /// A stop during the catch-up with tinyasr further behind than `stopCatchUpAllowance` (by one sample): the stop
    /// comes first, as before the pack (the user's decision): the stand-in finishes and its text is final; the pack's
    /// recognizer is cancelled for this dictation, and nothing it still posts counts. Edit, Enhance or Send then don't
    /// wait for tinyasr's replay, nor take a text that was never shown.
    func testAStopDuringTheCatchUpFarBehindEndsOnTheStandInsText() {
        self.downloading = [self.esitpt.name]
        self.completesOnFinish = false
        self.standInsComplete = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, noAnswerTimeout: 2.0, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.update(DictationCoordinatorTests.word("uno", 0.0, 0.5))
            tinyASR.callbacks.consumed?(32000 - 24001)
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { tinyASR.finishCalls }, 0)
        XCTAssertEqual(self.queue.sync { tinyASR.cancelCalls }, 1)
        XCTAssertEqual(self.queue.sync { standIn.finishCalls }, 1)
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 0)
        // Late words from the cancelled pack's recognizer change nothing, nor does its end.
        self.queue.sync {
            tinyASR.callbacks.update(fakeTranscript("uno", "dos", seconds: 1.0))
            tinyASR.callbacks.consumed?(32000)
            tinyASR.callbacks.completed()
        }
        usleep(200000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three")
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words three four", volatile: ""))
            standIn.callbacks.completed()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple words three four"])
        XCTAssertEqual(self.replacements, [])
        XCTAssertFalse(self.transcripts.contains("uno dos"))
        XCTAssertEqual(self.failures, [])
    }

    /// The stand-in ended during the catch-up before the stop (the pack's recognizer already writes alone, its text
    /// held): the stop waits for tinyasr whatever its backlog, since the stand-in's text stops where Apple did.
    func testAStopAfterTheStandInEndedDuringTheCatchUpWaitsForTinyASR() {
        self.downloading = [self.esitpt.name]
        self.completesOnFinish = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            standIn.callbacks.completed()
        }
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { tinyASR.finishCalls }, 1)
        XCTAssertEqual(self.queue.sync { tinyASR.cancelCalls }, 0)
        XCTAssertEqual(self.queue.sync { tinyASR.totalAppended }, 48000)
        self.queue.sync {
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno dos tres cuatro", volatile: ""))
            tinyASR.callbacks.completed()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["uno dos tres cuatro"])
        XCTAssertEqual(self.replacements, ["uno dos tres cuatro"])
    }

    /// tinyasr fails during the catch-up, before the stop: its text was never shown, and the stand-in writes on to the
    /// end, as when the pack can't be had.
    func testTinyASRFailingDuringTheCatchUpLeavesTheStandInWriting() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (standIn, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.update(DictationCoordinatorTests.word("uno", 0.0, 0.5))
            tinyASR.callbacks.failed()
        }
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, [])
        self.feed(coordinator, DictationCoordinatorTests.speech(0.5))
        XCTAssertEqual(self.queue.sync { standIn.totalAppended }, 40000)
        XCTAssertEqual(self.queue.sync { tinyASR.totalAppended }, 32000)
        XCTAssertEqual(self.queue.sync { tinyASR.cancelCalls }, 1)
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words three four", volatile: ""))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "apple words three four")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple es"])
        XCTAssertEqual(standIn.finishCalls, 1)
        XCTAssertEqual(self.replacements, [])
        XCTAssertFalse(self.transcripts.contains("uno"))
    }

    /// tinyasr fails after a stop during the catch-up: the stand-in's text is the result.
    func testTinyASRFailingAfterAStopDuringTheCatchUpKeepsTheStandInsText() {
        self.downloading = [self.esitpt.name]
        self.completesOnFinish = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        let (_, tinyASR) = self.handOver(coordinator)
        self.queue.sync {
            tinyASR.callbacks.consumed?(32000 - 16000)
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { tinyASR.finishCalls }, 1)
        self.queue.sync {
            tinyASR.callbacks.failed()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple words three"])
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.replacements, [])
    }

    /// The pack arrives before the stand-in has written anything: nothing to keep up with, tinyasr takes over at once.
    func testTheHandOverBeforeTheStandInWroteIsImmediate() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { self.made.count == 1 }
        let tinyASR = self.made[0]
        XCTAssertEqual(self.queue.sync { standIn.cancelCalls }, 1)
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .none])
        self.queue.sync {
            tinyASR.callbacks.update(DictationTranscript(finalized: "uno", volatile: ""))
        }
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "uno")
        XCTAssertEqual(self.replacements, [])
    }

    /// The caught-up rule alone: as many words as shown (anywhere); or something written, in a pause of at least
    /// `minimumPause` that tinyasr has heard into, with less than the allowance of the live audio left unheard (a word's
    /// end doesn't count).
    func testCaughtUpRule() {
        let second = 16000
        let pause = 6400
        func caughtUp(_ transcript: DictationTranscript?, _ shownText: String, unheard: Int, pauseSamples: Int) -> Bool {
            return DictationCoordinator.hasCaughtUp(transcript, shownText: shownText, unheardSamples: unheard, pauseSamples: pauseSamples, allowance: second, minimumPause: pause)
        }
        let two = DictationTranscript(finalized: "a b", volatile: "")
        // As many words: mid-speech too, whatever the backlog.
        XCTAssertTrue(caughtUp(DictationTranscript(finalized: "a b", volatile: " c"), "x y z", unheard: 10 * second, pauseSamples: 0))
        XCTAssertTrue(caughtUp(DictationTranscript(finalized: "", volatile: ""), "  ", unheard: 10 * second, pauseSamples: 0))
        XCTAssertTrue(caughtUp(nil, "", unheard: 10 * second, pauseSamples: 0))
        // Fewer words mid-speech, or in a pause shorter than the minimum: never, all of it heard or not.
        XCTAssertFalse(caughtUp(two, "x y z", unheard: 0, pauseSamples: 0))
        XCTAssertFalse(caughtUp(two, " x  y\nz ", unheard: 0, pauseSamples: pause - 1))
        // In a pause heard into, under the allowance.
        XCTAssertTrue(caughtUp(two, "x y z", unheard: 1000, pauseSamples: pause))
        XCTAssertTrue(caughtUp(two, "x y z", unheard: second - 1, pauseSamples: 10 * second))
        XCTAssertFalse(caughtUp(two, "x y z", unheard: second, pauseSamples: 10 * second))
        // A pause tinyasr hasn't heard into: the last words said may not be in its text yet.
        XCTAssertFalse(caughtUp(two, "x y z", unheard: pause + 100, pauseSamples: pause + 100))
        // Nothing written: never by the backlog.
        XCTAssertFalse(caughtUp(nil, "x", unheard: 0, pauseSamples: 10 * second))
        XCTAssertFalse(caughtUp(DictationTranscript(finalized: " ", volatile: ""), "x", unheard: 0, pauseSamples: 10 * second))
        XCTAssertFalse(caughtUp(DictationCoordinatorTests.word("a", 4.0, 5.0), "x y z", unheard: 2 * second, pauseSamples: 10 * second))
    }

    /// A stop before the pack: Apple's text is final, with no wait for the download (which goes on: its make isn't
    /// cancelled). The no-answer timeout applies; a pack arriving meanwhile doesn't take over.
    func testAStopBeforeThePackEndsOnTheStandInsText() {
        self.downloading = [self.esitpt.name]
        self.standInsComplete = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, noAnswerTimeout: 0.4, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words", volatile: ""))
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { standIn.finishCalls }, 1)
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple words"])
        XCTAssertFalse(self.makeEvents.contains("cancel es"), "\(self.makeEvents)")
        XCTAssertEqual(self.made.count, 1)
        XCTAssertEqual(self.made.first?.cancelCalls, 1)
        XCTAssertEqual(self.made.first?.totalAppended, 0)
        XCTAssertEqual(self.failures, [])
    }

    /// The pack can't be had: the stand-in goes on to the end and its text is final; no way back to the route that
    /// worked.
    func testAFailedDownloadLeavesTheStandInWritingToTheEnd() {
        self.downloading = [self.esitpt.name]
        self.failingRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.standInLanguages, ["es"])
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.routes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.standInEvents, [.asking, .writing])
        XCTAssertEqual(self.queue.sync { self.standIns[0].totalAppended }, 64000)
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple es"])
        XCTAssertEqual(self.failures, [])
    }

    /// No stand-in maker: a stop waits for the pack, as before.
    func testWithoutAStandInMakerTheStopWaitsForThePack() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        usleep(300000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
        XCTAssertEqual(self.made.first?.totalAppended, 16000)
        XCTAssertEqual(self.standInEvents, [])
    }

    /// The maker refuses (permission denied, no on-device model): the pack is waited for, as before, and the stand-in
    /// isn't asked for again for that language.
    func testARefusedStandInKeepsTheWaitAndIsNotAskedAgain() {
        self.downloading = [self.enru.name]
        self.refusesStandIn = true
        let identifier = FakeIdentifier { call, _ in call >= 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(5.5))
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.standInLanguages, ["ru"])
        XCTAssertEqual(self.standInEvents, [.asking, .none])
        XCTAssertFalse(self.queue.sync { coordinator.isStandingIn })
        self.queue.sync {
            coordinator.finish()
        }
        usleep(300000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live en"])
        XCTAssertEqual(self.made.first?.totalAppended, 88000)
    }

    /// A second switch while a stand-in writes: the stand-in and the make it stood in for are cancelled; the new
    /// route's pack downloads too, so a stand-in in the new language hears the whole capture again. The line stays
    /// hidden throughout.
    func testASecondSwitchWhileAStandInWritesStandsInAnew() {
        self.downloading = [self.enru.name, self.esitpt.name]
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["es": 0.9, "en": 0.1]
            case 2:
                return ["ru": 0.9, "es": 0.1]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.waitUntil { self.standIns.count == 1 }
        let first = self.standIns[0]
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standIns.count == 2 }
        XCTAssertEqual(self.standInLanguages, ["es", "ru"])
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"]), .pack(self.enru, languages: ["ru"])])
        XCTAssertTrue(self.makeEvents.contains("cancel es"), "\(self.makeEvents)")
        XCTAssertEqual(self.queue.sync { first.cancelCalls }, 1)
        let second = self.standIns[1]
        XCTAssertEqual(self.queue.sync { second.totalAppended }, 88000)
        XCTAssertLessThan(self.queue.sync { first.totalAppended }, 88000)
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .asking, .writing])
        self.queue.sync {
            first.callbacks.update(DictationTranscript(finalized: "apple old", volatile: ""))
        }
        XCTAssertFalse(self.queue.sync { self.transcripts.contains("apple old") })
        // The Russian pack arrives: the hand-over.
        let held = self.heldMakes
        XCTAssertEqual(held.count, 3)
        self.queue.sync {
            held[2]()
        }
        self.waitUntil { self.made.count == 1 }
        XCTAssertEqual(self.made[0].route, .pack(self.enru, languages: ["ru"]))
        XCTAssertEqual(self.queue.sync { self.made[0].totalAppended }, 88000)
        XCTAssertEqual(self.queue.sync { second.cancelCalls }, 1)
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .asking, .writing, .none])
    }

    /// Apple's recognizer fails before the stop: it is dropped (not asked for again), the text stays, and the pack is
    /// waited for, as before.
    func testAStandInThatFailsLeavesTheDictationToThePack() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple words", volatile: ""))
            standIn.callbacks.failed()
        }
        self.feed(coordinator, DictationCoordinatorTests.speech(0.5))
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, [])
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .none])
        XCTAssertEqual(self.standInLanguages, ["es"])
        XCTAssertEqual(self.queue.sync { standIn.totalAppended }, 16000)
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { self.made.count == 1 }
        XCTAssertEqual(self.queue.sync { self.made[0].totalAppended }, 24000)
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
    }

    /// After the stop, Apple's recognizer fails having written nothing while the pack is still coming: the pack writes,
    /// as without a stand-in (the no-answer timer armed for Apple's doesn't end it meanwhile).
    func testAStandInThatFailsEmptyAfterTheStopLeavesItToThePack() {
        self.downloading = [self.esitpt.name]
        self.standInsComplete = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, noAnswerTimeout: 0.3, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        self.queue.sync {
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { standIn.finishCalls }, 1)
        self.queue.sync {
            standIn.callbacks.failed()
        }
        usleep(500000)
        XCTAssertEqual(self.queue.sync { self.failures }, [])
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.standInEvents, [.asking, .writing, .none])
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
        XCTAssertEqual(self.made.first?.totalAppended, 16000)
        XCTAssertEqual(self.failures, [])
    }

    /// A stop while the stand-in is still being made (Apple's model being checked): whichever comes first writes.
    /// Here Apple's: it hears the whole capture and finishes at once.
    func testAStopWhileTheStandInIsBeingMadeWaitsForIt() {
        self.downloading = [self.esitpt.name]
        self.holdStandIns = true
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        usleep(200000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.standInEvents, [.asking])
        let heldStandIns = self.heldStandIns
        XCTAssertEqual(heldStandIns.count, 1)
        self.queue.sync {
            heldStandIns[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple es"])
        XCTAssertEqual(self.standIns.first?.totalAppended, 16000)
        XCTAssertEqual(self.standIns.first?.finishCalls, 1)
    }

    // MARK: - Stand-in fix pass (the review of 2026-11-18)

    /// Auto-Detect off with several enabled languages: the route writes each of them, Apple's would write only one. No
    /// stand-in: the pack is waited for, with its line.
    func testAutoDetectOffWithSeveralLanguagesHasNoStandIn() {
        self.downloading = [self.enru.name]
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.standInLanguages, [])
        XCTAssertEqual(self.standInEvents, [])
        XCTAssertFalse(self.queue.sync { coordinator.isStandingIn })
    }

    /// After the stop, the pack lands before the stand-in has written anything (and it never does): the pack writes,
    /// hearing the whole capture, rather than nothing. Apple's late text doesn't count.
    func testAPackAfterTheStopWritesWhenTheStandInWroteNothing() {
        self.downloading = [self.esitpt.name]
        self.standInsComplete = false
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, noAnswerTimeout: 0.5, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.waitUntil { self.standIns.count == 1 }
        let standIn = self.standIns[0]
        self.queue.sync {
            coordinator.finish()
        }
        XCTAssertEqual(self.queue.sync { standIn.finishCalls }, 1)
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        self.queue.sync {
            standIn.callbacks.update(DictationTranscript(finalized: "apple late", volatile: ""))
        }
        usleep(700000)
        XCTAssertEqual(self.queue.sync { self.finished }, ["live es"])
        XCTAssertEqual(self.made.first?.totalAppended, 16000)
        XCTAssertEqual(standIn.cancelCalls, 1)
        XCTAssertFalse(self.transcripts.contains("apple late"))
        XCTAssertEqual(self.failures, [])
    }

    /// The same when the text shown is an earlier route's (tinyasr's English before a switch to the downloading
    /// Spanish pack), not the stand-in's: the stand-in wrote nothing, so the pack writes.
    func testAPackAfterTheStopWritesWhenOnlyAnEarlierRouteWrote() {
        self.downloading = [self.esitpt.name]
        self.standInsComplete = false
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, noAnswerTimeout: 0.5, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.made.count == 1 }
        let english = self.made[0]
        self.queue.sync {
            english.callbacks.update(DictationTranscript(finalized: "hello there", volatile: ""))
        }
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.standInLanguages, ["es"])
        XCTAssertEqual(self.queue.sync { self.transcripts.last }, "hello there")
        self.queue.sync {
            coordinator.finish()
        }
        let held = self.heldMakes
        XCTAssertEqual(held.count, 1)
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
        XCTAssertEqual(self.made.count, 2)
        XCTAssertEqual(self.made.last?.totalAppended, 48000)
    }

    /// A language whose stand-in Apple doesn't run on this phone (remembered for the launch): not asked for, and the
    /// line is never hidden for it; the pack is waited for.
    func testARuledOutLanguageIsNotAskedForAndHidesNoLine() {
        self.downloading = [self.esitpt.name]
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true, standInsRuledOut: ["es"])
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        usleep(300000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.standInLanguages, [])
        XCTAssertEqual(self.standInEvents, [])
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["live es"])
    }

    // MARK: - Stand-in fix pass 2 (the review of the fix pass, 2026-11-18)

    /// Nothing downloads: the languages ruled out for a stand-in (the session reads Speech Recognition's status for them
    /// on the main queue) are never read.
    func testTheRuledOutLanguagesAreNotReadWithoutADownload() {
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: nil, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.ruledOutReads, 0)
        XCTAssertEqual(self.standInLanguages, [])
    }

    /// A pack that downloads: they are read when a stand-in is first considered (a pack downloads and the language is
    /// known), once in the dictation, a second stand-in included.
    func testTheRuledOutLanguagesAreReadOnceWhenAStandInIsFirstConsidered() {
        self.downloading = [self.enru.name, self.esitpt.name]
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 1:
                return ["es": 0.9, "en": 0.1]
            case 2:
                return ["ru": 0.9, "es": 0.1]
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        // The starting pack downloads, but no language is known yet.
        XCTAssertEqual(self.makeRoutes.count, 1)
        XCTAssertEqual(self.ruledOutReads, 0)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.standIns.count == 1 }
        XCTAssertEqual(self.ruledOutReads, 1)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standIns.count == 2 }
        XCTAssertEqual(self.ruledOutReads, 1)
    }

    // MARK: - SpeechAnalyzer forced (the user, 2026-11-18)

    /// A language Apple's model is installed for starts on SpeechAnalyzer (a system route), even where a pack writes it;
    /// nothing is asked to be installed.
    func testAnInstalledLanguageStartsOnSpeechAnalyzer() {
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["en", "ru", "de"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("ru")])
        XCTAssertEqual(self.wantedModels, [])
        XCTAssertEqual(self.finished, ["live ru"])
    }

    /// A sure language whose model is installed is switched to on SpeechAnalyzer, though the current pack writes it;
    /// the first candidate's (en) model, supported but not installed, was asked for at the start.
    func testASureInstalledLanguageSwitchesToSpeechAnalyzer() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["en", "ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .system("ru")])
        XCTAssertEqual(self.routes, [.system("ru")])
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.wantedModels, ["en"])
    }

    /// Apple's model not installed: tinyasr writes as without the flag (its pack), and iOS is asked once for the model;
    /// a later sure verdict of the same language asks nothing more.
    func testANotInstalledLanguageAsksForItsModelOnceAndStaysOnTinyASR() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["es"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["es"], installed: []))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.makeRoutes, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.confirmed, ["es"])
        XCTAssertEqual(self.wantedModels, ["es"])
    }

    /// A sure language no pack writes and Apple's model not installed: no route this time (the dictation stays where it
    /// is), and its model is asked for.
    func testASureLanguageOnlyAppleWouldWriteAsksForItsModel() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["de": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["de"], installed: []))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.routes, [])
        XCTAssertEqual(self.wantedModels, ["de"])
    }

    /// Only the starting candidate's or a sure language's model is asked for, never `routeAmong`'s guess at the stop.
    func testRouteAmongNeverAsksForAModel() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.5, "pt": 0.3, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["en", "es"], installed: ["en"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es", "pt", "en"])])
        XCTAssertEqual(self.wantedModels, [])
    }

    /// A language whose only candidate route is Apple's, with the model not installed: no route at all, unavailable
    /// as today, its model asked for first.
    func testOnlyAnUninstalledAppleLanguageIsUnavailableAndAsksForItsModel() {
        let coordinator = self.makeCoordinator(candidates: ["de"], identifier: nil, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["de"], installed: []))
        self.feed(coordinator, DictationCoordinatorTests.speech(0.2))
        XCTAssertEqual(self.failures, [.unavailable])
        XCTAssertEqual(self.wantedModels, ["de"])
    }

    /// SpeechAnalyzer can't be made at the start (no audio format): the language goes to its pack instead, not to the
    /// end of the dictation.
    func testASpeechAnalyzerThatCantBeMadeAtTheStartFallsBackToThePack() {
        self.failingSystemRoutes = ["ru"]
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("ru"), .pack(self.enru, languages: ["ru", "en"])])
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, ["live ru"])
        XCTAssertEqual(self.wantedModels, [])
    }

    /// SpeechAnalyzer can't be made at a switch: the sure language's pack instead.
    func testASpeechAnalyzerThatCantBeMadeAtASwitchFallsBackToThePack() {
        self.failingSystemRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["es"], installed: ["es"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .system("es"), .pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.routes, [.system("es"), .pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.confirmed, ["es"])
    }

    /// The stand-in isn't asked for a language SpeechAnalyzer serves: it is the route, and no pack downloads for it.
    func testNoStandInForALanguageSpeechAnalyzerServes() {
        self.downloading = [self.enru.name]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], standIn: true, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 1 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .system("ru")])
        XCTAssertEqual(self.standInLanguages, [])
        XCTAssertEqual(self.made.first?.route, .system("ru"))
    }

    // MARK: - The review of Force SpeechAnalyzer (fix pass)

    /// tinylid v12's classes (15 languages and `other`; no Polish), as the model the tests run lists them
    /// (`DictationReplayTests.testTheModelsClasses`).
    private static let v12Classes: Set<String> = ["de", "en", "es", "fa", "fr", "it", "ja", "km", "ko", "other", "pt", "ru", "uk", "uz", "yue", "zh"]

    /// The review's I2 (its Polish scenario): a Polish keyboard, Apple's Polish installed (the dictation on it), and
    /// tinylid, which has no Polish class, hearing `other` 0.80 and uk 0.12 at the stop. `other` most likely is Polish,
    /// so `routeAmong` (uk at its floor) doesn't take the dictation: no pass, Apple's Polish stays.
    func testTheStopKeepsAFallbackTinyLIDHasNoClassFor() {
        let identifier = FakeIdentifier { _, _ in ["other": 0.8, "uk": 0.12, "ru": 0.05, "en": 0.03] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["pl", "en"], installed: ["pl"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("pl")])
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// The same after an `other` confirmation (Polish confirmed for `other` 0.9 at 2 s): the stop moves only on a sure
    /// real verdict, and `routeAmong` (uk 0.2, unsure) doesn't count, since tinylid can't name Polish.
    func testAfterAnOtherConfirmationTheStopDoesntRouteAmongPastAFallbackTinyLIDCantName() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "uk": 0.05, "en": 0.05] : ["other": 0.7, "uk": 0.2, "ru": 0.1] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["pl", "en"], installed: ["pl"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
    }

    /// After that `other` confirmation a real language sure at the stop still moves it (es 0.8: its pack's pass).
    func testAfterAnOtherConfirmationOfAnUnnamedFallbackASureLanguageStillMovesTheStop() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.9, "uk": 0.05, "en": 0.05] : ["es": 0.8, "other": 0.15, "en": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["pl", "en"], installed: ["pl"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.confirmed, ["es"])
    }

    /// A fallback tinylid has a class for (ru): `routeAmong` still comes first with `other` on top (the pt case).
    func testTheStopsRouteAmongStillComesFirstForAFallbackTinyLIDNames() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.7, "pt": 0.2, "en": 0.05, "ru": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, otherFallback: "ru", identifiedLanguages: DictationCoordinatorTests.v12Classes)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["pt", "en"])])
        XCTAssertEqual(self.finished, ["file pt"])
    }

    /// Ruling (the brief's "keep the current route"): with the dictation not on the fallback's route (no `other`
    /// confirmation yet), an unnamed fallback skips only `routeAmong`; `other` sure at the stop's bar still takes it to
    /// the fallback's route, as before: here Apple's Polish pass, not en-ru-uk's in Ukrainian.
    func testTheStopTakesAnUnnamedFallbacksRouteOverRouteAmong() {
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["other": 0.8, "uk": 0.12, "ru": 0.05, "en": 0.03] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["pl", "en", "ru"], installed: ["pl"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.system("pl")])
        XCTAssertEqual(self.finished, ["file pl"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// Overturned ruling (c): a real language found at the stop is reported only when it is sure at the live bar for
    /// that much speech (es 0.65 after 3 s, under 0.75: the pass writes it, unreported).
    func testTheStopsVerdictUnderTheLiveBarIsNotReported() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.65, "en": 0.35] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.queue.sync { coordinator.language }, "es")
    }

    /// Sure at the live bar (es 0.8 after 3 s) and the pass wrote: reported.
    func testTheStopsVerdictAtTheLiveBarIsReportedWhenThePassWrites() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.8, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["file es"])
        XCTAssertEqual(self.confirmed, ["es"])
    }

    /// Sure at the live bar, but the pass wrote nothing (its pack isn't on the device): not reported, and `language`
    /// doesn't claim it (the live text, English's, stays).
    func testTheStopsVerdictIsNotReportedWhenThePassWritesNothing() {
        self.fileWritesNothing = true
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.8, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.finished, ["live en"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertNil(self.queue.sync { coordinator.confirmedLanguage })
        XCTAssertEqual(self.queue.sync { coordinator.language }, "en")
    }

    /// Sure at the live bar on the route already (ru on en-ru-uk [en, ru]): no pass, reported.
    func testTheStopsVerdictOnTheSameRouteIsReported() {
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["ru": 0.8, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier)
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.confirmed, ["ru"])
    }

    /// The review's M1: a sure ru on en-ru-uk [en, ru] switches to Apple's Russian, which can't be made; its pack is the
    /// route that worked, so the dictation goes back to it with ru still confirmed.
    func testAFailedAppleSwitchWithinThePackKeepsTheConfirmation() {
        self.failingSystemRoutes = ["ru"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["ru": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .system("ru"), .pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        XCTAssertEqual(self.queue.sync { coordinator.language }, "ru")
    }

    /// The review's I3: Apple's recognizer whose making never answers is given up on at `systemMakeTimeout`, as one
    /// that can't be made: the language's pack writes it, and the stop doesn't wait on it. Should it answer late, it is
    /// cancelled.
    func testASpeechAnalyzerMakeThatNeverAnswersFallsBackToThePack() {
        self.heldSystemRoutes = ["ru"]
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], systemMakeTimeout: 0.2, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("ru"), .pack(self.enru, languages: ["ru", "en"])])
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, ["live ru"])
        XCTAssertTrue(self.logs.contains(where: { $0.contains("not made in 0.2 s") }), "\(self.logs)")
        // The late answer.
        self.queue.sync {
            for make in self.heldMakes {
                make()
            }
        }
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.made.last?.route, .system("ru"))
        XCTAssertEqual(self.made.last?.cancelCalls, 1)
    }

    /// The same at a switch: the sure language's pack instead.
    func testASpeechAnalyzerMakeThatNeverAnswersAtASwitchFallsBackToThePack() {
        self.heldSystemRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], systemMakeTimeout: 0.2, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["es"], installed: ["es"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .system("es"), .pack(self.esitpt, languages: ["es"])])
        XCTAssertEqual(self.confirmed, ["es"])
    }

    /// The review's M5: a cancel during Apple's pass at the stop cancels the pass, and nothing finishes.
    func testACancelDuringApplesPassCancelsIt() {
        self.holdFilePasses = true
        let identifier = FakeIdentifier { call, _ in call >= 2 ? ["es": 0.8, "en": 0.2] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["es"], installed: ["es"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { self.fileRoutes.count == 1 }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.system("es")])
        self.queue.sync {
            coordinator.cancel()
        }
        XCTAssertEqual(self.fileCancels, 1)
        self.queue.sync {
            for pass in self.heldFilePasses {
                pass()
            }
        }
        usleep(100000)
        XCTAssertEqual(self.queue.sync { self.finished }, [])
        XCTAssertEqual(self.confirmed, [])
    }

    /// The review's I3, the stand-in: Apple's stand-in whose making never answers is taken as refused at
    /// `standInMakeTimeout`. A pack whose download failed meanwhile then doesn't leave the stop waiting forever: the
    /// dictation goes back to the route that worked, as without a stand-in. Its late answer is let go.
    func testAStandInMakeThatNeverAnswersIsTakenAsRefused() {
        self.downloading = [self.esitpt.name]
        self.failingRoutes = ["es"]
        self.holdStandIns = true
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true, standInMakeTimeout: 0.3)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standInLanguages == ["es"] }
        let held = self.heldMakes
        self.queue.sync {
            // The pack's download fails while the stand-in is being made; then the stop.
            held[0]()
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty || !self.failures.isEmpty }
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, ["live en"])
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"]), .pack(self.enru, languages: ["en", "ru"])])
        XCTAssertTrue(self.logs.contains(where: { $0.contains("not made in 0.3 s") }), "\(self.logs)")
        self.queue.sync {
            for make in self.heldStandIns {
                make()
            }
        }
        self.waitUntil { self.standIns.count == 1 && self.standIns[0].cancelCalls == 1 }
    }

    // MARK: - The review of the flag's fix pass (fix pass 2)

    // I-1 (the user, 2026-11-19: "Stay in that language"): when the current route's language is one tinylid has no
    // class for (Apple's Polish, which v12 can't name), `other` on top stands for that language, not the keyboard's
    // fallback: during the recording no switch to the fallback; at the stop neither `routeAmong` nor the fallback. Only a
    // sure real verdict moves it.

    private static let polishRoute = SpeechAnalyzerLanguages(supported: ["pl", "en"], installed: ["pl"])

    /// The Polish app language starts Apple's Polish; an English keyboard makes `other`'s fallback English. `other` 0.9
    /// at 1 s stands for the route's Polish: no switch to English, no English model asked for, nothing reported, and the
    /// stop (`other` again) stays too.
    func testASureOtherStaysInTheRoutesLanguageTinyLIDHasNoClassFor() {
        let identifier = FakeIdentifier { _, _ in ["other": 0.9, "en": 0.05, "uk": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        XCTAssertEqual(identifier.windows.count, 1)
        XCTAssertEqual(self.queue.sync { coordinator.route }, .system("pl"))
        XCTAssertEqual(self.queue.sync { coordinator.language }, "pl")
        XCTAssertTrue(self.logs.contains(where: { $0.contains("other 0.90, en 0.05, uk 0.05 → pl") }), "\(self.logs)")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.makeRoutes, [.system("pl")])
        XCTAssertEqual(self.routes, [])
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
        XCTAssertEqual(self.confirmed, [])
        XCTAssertEqual(self.wantedModels, [])
    }

    /// The stop on Apple's Polish with the English keyboard's fallback: `other` 0.80, uk 0.12. `routeAmong` (uk at its
    /// floor) doesn't take it, although the fallback is a class: the route's language is not.
    func testTheStopStaysInTheRoutesUnnamedLanguageOverRouteAmong() {
        let identifier = FakeIdentifier { _, _ in ["other": 0.8, "uk": 0.12, "ru": 0.05, "en": 0.03] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// The same with no real class at the floor (`other` 0.80, en 0.05): not the fallback's route either (English's
    /// pass, before).
    func testTheStopStaysInTheRoutesUnnamedLanguageOverTheFallback() {
        let identifier = FakeIdentifier { _, _ in ["other": 0.8, "en": 0.05, "uk": 0.05, "ru": 0.05, "es": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
        XCTAssertEqual(self.wantedModels, [])
    }

    /// A real class winning `routeAmong` while unsure (uk 0.45, `other` 0.40) doesn't replace Apple's Polish either.
    func testAnUnsureRealLanguageAtTheStopDoesntMoveAnUnnamedRoute() {
        let identifier = FakeIdentifier { _, _ in ["uk": 0.45, "other": 0.4, "ru": 0.1, "en": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
    }

    /// The review of fix pass 2, I1 (the user, 2026-11-19: "0.80, the switch bar"): a real language at the stop's 0.60
    /// but under the switch bar (uk 0.65) doesn't move it (before: its pass, unreported).
    func testARealLanguageUnderTheSwitchBarAtTheStopDoesntMoveAnUnnamedRoute() {
        let identifier = FakeIdentifier { call, _ in call >= 1 ? ["uk": 0.65, "other": 0.3, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.fileRoutes.count, 0)
        XCTAssertEqual(self.finished, ["live pl"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// I1 at the stop: a real language at the switch bar (ru 0.82) moves it (its pass, unreported under the live bar
    /// for 1.5 s, 0.85).
    func testARealLanguageAtTheSwitchBarAtTheStopMovesAnUnnamedRoute() {
        let identifier = FakeIdentifier { call, _ in call >= 1 ? ["ru": 0.82, "other": 0.13, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.finished, ["file ru"])
        XCTAssertEqual(self.confirmed, [])
    }

    /// Scores for Polish as v12 hears it, never sure (`other` under the bar for 10 s of speech too).
    private static let unsurePolish: [String: Double] = ["other": 0.45, "uk": 0.35, "en": 0.2]

    /// I1 during the recording, nothing confirmed: uk 0.52 after 12 s of speech (the bar 0.50 there) is under the
    /// switch bar, so Apple's Polish stays (before: a switch to en-ru-uk's Ukrainian).
    func testAnUnsureLeaveAfterTwelveSecondsStaysInAnUnnamedRoute() {
        let identifier = FakeIdentifier { _, seconds in seconds >= 11.0 ? ["uk": 0.52, "other": 0.3, "ru": 0.18] : DictationCoordinatorTests.unsurePolish }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(12.0) + DictationCoordinatorTests.silence(1.5))
        XCTAssertEqual(identifier.windows.count, 5)
        XCTAssertGreaterThanOrEqual(identifier.windows.last ?? 0.0, 11.0)
        XCTAssertTrue(self.logs.contains(where: { $0.contains("uk 0.52, other 0.30, ru 0.18,") }), "\(self.logs)")
        XCTAssertEqual(self.makeRoutes, [.system("pl")])
        XCTAssertEqual(self.routes, [])
        XCTAssertEqual(self.queue.sync { coordinator.language }, "pl")
        XCTAssertEqual(self.confirmed, [])
    }

    /// I1 the same after an `other` confirmation of Polish (0.9 at 1 s, no real one before it): its bar is the
    /// switch bar too, not none (before: no real confirmation, so uk 0.52 at 12 s switched).
    func testAnUnsureLeaveAfterAnOtherConfirmationStaysInAnUnnamedRoute() {
        let identifier = FakeIdentifier { _, seconds in
            if seconds < 1.5 {
                return ["other": 0.9, "en": 0.05, "uk": 0.05]
            }
            return seconds >= 11.0 ? ["uk": 0.52, "other": 0.3, "ru": 0.18] : DictationCoordinatorTests.unsurePolish
        }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        self.feed(coordinator, DictationCoordinatorTests.speech(10.5) + DictationCoordinatorTests.silence(1.5))
        XCTAssertEqual(identifier.windows.count, 5)
        XCTAssertGreaterThanOrEqual(identifier.windows.last ?? 0.0, 11.0)
        XCTAssertEqual(self.makeRoutes, [.system("pl")])
        XCTAssertEqual(self.routes, [])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        XCTAssertEqual(self.confirmed, [])
    }

    /// I1 during the recording: a real language at the switch bar (ru 0.85 after 2 s, the bar 0.75 there) leaves
    /// Apple's Polish.
    func testARealLanguageAtTheSwitchBarLeavesAnUnnamedRouteLive() {
        let identifier = FakeIdentifier { _, seconds in seconds >= 1.5 ? ["ru": 0.85, "other": 0.1, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.makeRoutes, [.system("pl"), .pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.routes, [.pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.confirmed, ["ru"])
    }

    /// A sure real verdict at the stop (ru 0.9) moves it, and is reported once its pass writes.
    func testASureRealVerdictAtTheStopMovesAnUnnamedRoute() {
        let identifier = FakeIdentifier { call, _ in call >= 1 ? ["ru": 0.9, "other": 0.05, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.finished, ["file ru"])
        XCTAssertEqual(self.confirmed, ["ru"])
    }

    /// During the recording a sure real verdict (ru 0.9 at 1 s) switches away from Apple's Polish, as before.
    func testASureRealVerdictSwitchesAwayFromAnUnnamedRoute() {
        let identifier = FakeIdentifier { call, _ in call == 0 ? ["ru": 0.9, "other": 0.05, "en": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.system("pl"), .pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.routes, [.pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.confirmed, ["ru"])
    }

    /// The pin the reviewer asked for: the cost of I2's exception (the fallback unnamed, the route named). A Polish
    /// keyboard's user (fallback Polish, Apple's installed) says a short Portuguese phrase on en-ru-uk, with pt.wav's
    /// profile cut at 2.6 s (`other` 0.42 at 1 s, 0.66 at 2 s, 0.68 / pt 0.15 at the stop): `other` stands for Polish, so
    /// `routeAmong`'s Portuguese pass is skipped and Apple's Polish pass writes the Portuguese speech.
    func testAPolishKeyboardsShortPortuguesePhraseGetsApplesPolishPass() {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 0:
                return ["other": 0.42, "pt": 0.24, "uk": 0.16, "en": 0.1, "es": 0.08]
            case 1:
                return ["other": 0.66, "pt": 0.12, "es": 0.05, "en": 0.1, "uk": 0.07]
            default:
                return ["other": 0.68, "pt": 0.15, "es": 0.04, "en": 0.08, "uk": 0.05]
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "pl"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.6))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(identifier.windows.count, 3)
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en"])])
        XCTAssertEqual(self.fileRoutes.map { $0.0 }, [.system("pl")])
        XCTAssertEqual(self.finished, ["file pl"])
        XCTAssertEqual(self.confirmed, [])
    }

    // M-a (overturning the stand-in's limit): `standInMakeTimeout` gives up on the stand-in only when something waits on
    // it (a pack whose make failed meanwhile, or the stop); otherwise one that answers late is still used.

    /// Past the limit with nothing waiting (the pack still downloads, no stop), the late stand-in writes, and its
    /// language isn't refused.
    func testALateStandInIsUsedWhenNothingWaitsOnIt() {
        self.downloading = [self.esitpt.name]
        self.holdStandIns = true
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true, standInMakeTimeout: 0.2)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standInLanguages == ["es"] }
        self.waitUntil { self.logs.contains(where: { $0.contains("not made in 0.2 s") }) }
        self.queue.sync {
            for make in self.heldStandIns {
                make()
            }
        }
        self.waitUntil { self.standIns.count == 1 }
        self.queue.sync {
        }
        XCTAssertTrue(self.queue.sync { coordinator.isStandingIn })
        XCTAssertEqual(self.standIns.first?.cancelCalls, 0)
        XCTAssertEqual(self.standIns.first?.totalAppended, 40000)
        // The line (the review of fix pass 2, M4): asked for, shown at the limit as after a refusal, hidden once it
        // writes.
        XCTAssertEqual(self.standInEvents, [.asking, .none, .writing])
        XCTAssertFalse(self.logs.contains(where: { $0.contains("taken as refused") }), "\(self.logs)")
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.finished, ["apple es"])
    }

    /// Past the limit with nothing waiting, then the stop: it gives up on the stand-in at once (it never answers) and
    /// waits for the pack, which writes.
    func testAStopAfterTheLimitGivesUpOnAStandInThatNeverAnswers() {
        self.downloading = [self.esitpt.name]
        self.holdStandIns = true
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true, standInMakeTimeout: 0.2)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standInLanguages == ["es"] }
        self.waitUntil { self.logs.contains(where: { $0.contains("not made in 0.2 s") }) }
        self.queue.sync {
            coordinator.finish()
        }
        // The stop gives up on it before the pack lands (the review of fix pass 2, M2: the line is `none` from the
        // limit already, so only the log tells it; without that, the pack landing would end the wait anyway).
        self.waitUntil { self.logs.contains(where: { $0.contains("the stop waits on it: given up on") }) }
        XCTAssertEqual(self.queue.sync { coordinator.standInState }, DictationCoordinator.StandInState.none)
        let held = self.heldMakes
        XCTAssertEqual(held.count, 1)
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, ["live es"])
        self.queue.sync {
            for make in self.heldStandIns {
                make()
            }
        }
        self.waitUntil { self.standIns.count == 1 && self.standIns[0].cancelCalls == 1 }
    }

    /// Past the limit with nothing waiting, then the pack's download fails: it gives up on the stand-in at once and goes
    /// back to the route that worked, as without a stand-in.
    func testAPackFailingAfterTheLimitGivesUpOnTheStandIn() {
        self.downloading = [self.esitpt.name]
        self.failingRoutes = ["es"]
        self.holdStandIns = true
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, standIn: true, standInMakeTimeout: 0.2)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.standInLanguages == ["es"] }
        self.waitUntil { self.logs.contains(where: { $0.contains("not made in 0.2 s") }) }
        let held = self.heldMakes
        self.queue.sync {
            held[0]()
        }
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en", "ru"]), .pack(self.esitpt, languages: ["es"]), .pack(self.enru, languages: ["en", "ru"])])
        XCTAssertEqual(self.queue.sync { coordinator.standInState }, DictationCoordinator.StandInState.none)
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty || !self.failures.isEmpty }
        XCTAssertEqual(self.failures, [])
        XCTAssertEqual(self.finished, ["live en"])
    }

    // M-b: Apple's recognizer for a system route that can't be made, or isn't made in time, is reported
    // (`speechAnalyzerNotMade`), once per language a dictation: the session lets a "nothing to install" mark of that
    // language go, so a later dictation asks iOS again.

    func testASystemRecognizerThatCantBeMadeIsReported() {
        self.failingSystemRoutes = ["ru"]
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.notMade, ["ru"])
        // A definite failure: its mark doesn't come back in the launch (the review of fix pass 3, finding 1).
        XCTAssertEqual(self.notMadeMisses, [.failed])
    }

    func testASystemRecognizerNotMadeInTimeIsReported() {
        self.heldSystemRoutes = ["ru"]
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], systemMakeTimeout: 0.2, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.notMade, ["ru"])
        // The limit, not a failure: a later "nothing to install" answer counts the language again (finding 1).
        XCTAssertEqual(self.notMadeMisses, [.timedOut])
        XCTAssertEqual(self.finished, ["live ru"])
    }

    /// The user, 2026-11-21 ("Count as timeouts"): Apple's recognizer not made for now (its analyzer didn't start, no
    /// audio format; `.unavailableNow`) is reported as a timeout, so a "nothing to install" mark it heals doesn't stick
    /// for the launch: a cold start's failure must not leave a language no pack writes without dictation until the app
    /// restarts. The dictation goes on as after any failed make: the starting route without Apple.
    func testASystemRecognizerNotMadeForNowIsReportedAsATimeout() {
        self.transientlyFailingSystemRoutes = ["ru"]
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: nil, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        self.queue.sync {
            coordinator.finish()
        }
        self.waitUntil { !self.finished.isEmpty }
        XCTAssertEqual(self.notMade, ["ru"])
        XCTAssertEqual(self.notMadeMisses, [.timedOut])
        XCTAssertEqual(self.makeRoutes.first, .system("ru"))
        XCTAssertEqual(self.makeRoutes.count, 2, "\(self.makeRoutes)")
    }

    /// A pack's recognizer that can't be made reports nothing.
    func testAPackThatCantBeMadeReportsNoSystemRecognizer() {
        self.failingRoutes = ["es"]
        let identifier = FakeIdentifier { call, _ in call == 1 ? ["es": 0.9, "en": 0.1] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        self.waitUntil { self.made.count == 2 }
        XCTAssertEqual(self.notMade, [])
    }

    /// I-1 with M-b's case (the advisor's review of this pass): Apple's Polish is never made, and meanwhile `other`
    /// confirmed Polish. At the limit the dictation goes to its starting route without Apple (en-ru-uk), and `other`'s
    /// guess goes with Polish's route: the dictation's language is English, which tinylid names, so `other` follows the
    /// keyboard rule again (no Polish left on an English pack, no Polish stand-in).
    func testAnOtherConfirmationGoesWithAnUnnamedRouteThatCantBeMade() {
        self.heldSystemRoutes = ["pl"]
        let identifier = FakeIdentifier { _, _ in ["other": 0.9, "en": 0.05, "uk": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["pl", "en"], identifier: identifier, system: [], otherFallback: "en", identifiedLanguages: DictationCoordinatorTests.v12Classes, systemMakeTimeout: 1.5, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        XCTAssertEqual(identifier.windows.count, 1)
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        self.waitUntil { self.made.count == 1 }
        XCTAssertEqual(self.makeRoutes, [.system("pl"), .pack(self.enru, languages: ["en"])])
        XCTAssertEqual(self.notMade, ["pl"])
        XCTAssertNil(self.queue.sync { coordinator.confirmedLanguage })
        XCTAssertEqual(self.queue.sync { coordinator.language }, "en")
        self.feed(coordinator, DictationCoordinatorTests.speech(1.0))
        XCTAssertEqual(identifier.windows.count, 2)
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "en")
        XCTAssertTrue(self.logs.contains(where: { $0.contains("other 0.90, en 0.05, uk 0.05 → en,") }), "\(self.logs)")
        XCTAssertEqual(self.confirmed, [])
    }

    // MARK: - The review of fix pass 3 (fix pass 4)

    /// Finding 2: the bar out of an unnamed language is the last real confirmation's when there is one
    /// (`lastRealConfirmed ?? unnamed`, fix pass 3's ruling). Russian confirmed for real at 1 s, then `other` (a Polish
    /// keyboard's fallback, Apple's Polish installed) takes the dictation to Apple's Polish at 2 s; at 5 s Russian at 0.62
    /// goes back, at its own bar for 5–10 s of speech (0.60), not the switch bar.
    private func russianThenPolish(thenAt5s scores: [String: Double]) -> DictationCoordinator {
        let identifier = FakeIdentifier { call, _ in
            switch call {
            case 0:
                return ["ru": 0.9, "en": 0.05, "uk": 0.05]
            case 1:
                return ["other": 0.9, "uk": 0.05, "ru": 0.05]
            case 2:
                return scores
            default:
                return DictationCoordinatorTests.unsure
            }
        }
        let coordinator = self.makeCoordinator(candidates: ["en", "ru"], identifier: identifier, system: [], otherFallback: "pl", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: DictationCoordinatorTests.polishRoute)
        self.feed(coordinator, DictationCoordinatorTests.speech(2.5))
        XCTAssertEqual(identifier.windows.count, 2)
        self.waitUntil { coordinator.route == .system("pl") }
        XCTAssertEqual(self.confirmed, ["ru"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        self.feed(coordinator, DictationCoordinatorTests.speech(3.0))
        XCTAssertEqual(identifier.windows.count, 3)
        return coordinator
    }

    func testLeavingAnUnnamedLanguageForTheLastRealOneTakesItsOwnBar() {
        let coordinator = self.russianThenPolish(thenAt5s: ["ru": 0.62, "uk": 0.2, "other": 0.18])
        self.waitUntil { coordinator.route != .system("pl") }
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        XCTAssertEqual(self.queue.sync { coordinator.route?.languages.contains("ru") }, true, "\(self.logs)")
    }

    /// Any other real language still needs the switch bar: Ukrainian at 0.62 leaves the dictation in Apple's Polish.
    func testLeavingAnUnnamedLanguageForAnotherOneTakesTheSwitchBar() {
        let coordinator = self.russianThenPolish(thenAt5s: ["uk": 0.62, "ru": 0.2, "other": 0.18])
        XCTAssertTrue(self.logs.contains(where: { $0.contains("uk 0.62, ru 0.20, other 0.18") }), "\(self.logs)")
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "pl")
        XCTAssertEqual(self.queue.sync { coordinator.route }, .system("pl"))
    }

    /// Deferred minor 3 (the review of fix pass 3, finding 7; the user, 2026-11-21: "Do the deferred minors"): Apple's
    /// route for a confirmed language that can't be made, before any route has worked, goes to that language's route
    /// without Apple, as it does after one has: not the starting route, which ignored it. A Russian keyboard's `other`
    /// confirms Russian at 1 s while the English pack still downloads; Apple's Russian fails; the dictation goes to
    /// en-ru-uk [ru] with Russian still confirmed (before: en-ru-uk [en], the confirmation dropped).
    func testAConfirmedLanguageWhoseAppleRouteFailsFirstGoesToItsOwnRoute() {
        self.downloading = ["en-ru-uk"]
        self.failingSystemRoutes = ["ru"]
        let identifier = FakeIdentifier { call, _ in call == 0 ? ["other": 0.9, "en": 0.05, "uk": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["en"], identifier: identifier, system: [], otherFallback: "ru", identifiedLanguages: DictationCoordinatorTests.v12Classes, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.makeRoutes.count == 3 }
        XCTAssertEqual(self.makeRoutes, [.pack(self.enru, languages: ["en"]), .system("ru"), .pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.notMade, ["ru"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        XCTAssertEqual(self.queue.sync { coordinator.language }, "ru")
        XCTAssertEqual(self.confirmed, [])
    }

    /// The review of deferred minor 3: when the starting route already writes the confirmed language, it is still the
    /// route taken, with its siblings. Russian sure at 1 s while Apple's Russian is being made, then the make limit: the
    /// starting route without Apple, en-ru-uk [ru, en], not en-ru-uk [ru] (English later would need a switch).
    func testAConfirmedLanguageTheStartingRouteWritesKeepsItsSiblings() {
        self.heldSystemRoutes = ["ru"]
        let identifier = FakeIdentifier { call, _ in call == 0 ? ["ru": 0.9, "en": 0.05, "uk": 0.05] : DictationCoordinatorTests.unsure }
        let coordinator = self.makeCoordinator(candidates: ["ru", "en"], identifier: identifier, system: [], systemMakeTimeout: 1.5, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        self.waitUntil { self.makeRoutes.count == 2 }
        XCTAssertEqual(self.makeRoutes, [.system("ru"), .pack(self.enru, languages: ["ru", "en"])])
        XCTAssertEqual(self.notMadeMisses, [.timedOut])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
    }

    // MARK: - The review of fix pass 2 (fix pass 3)

    /// M1: an `other`-made confirmation goes with a route that can't be made only when the route taken instead doesn't
    /// write its language. A Russian keyboard's fallback, Apple's Russian never made (the limit), `other` 0.9 at 1 s
    /// confirming Russian meanwhile: the starting route without Apple, en-ru-uk [ru], writes Russian, so it stays
    /// confirmed (before: dropped).
    func testAnOtherConfirmationStaysWithAnAlternativeThatWritesItsLanguage() {
        self.heldSystemRoutes = ["ru"]
        let identifier = FakeIdentifier { _, _ in ["other": 0.9, "en": 0.05, "uk": 0.05] }
        let coordinator = self.makeCoordinator(candidates: ["ru"], identifier: identifier, system: [], otherFallback: "ru", identifiedLanguages: DictationCoordinatorTests.v12Classes, systemMakeTimeout: 1.5, speechAnalyzer: SpeechAnalyzerLanguages(supported: ["ru"], installed: ["ru"]))
        self.feed(coordinator, DictationCoordinatorTests.speech(1.5))
        XCTAssertEqual(identifier.windows.count, 1)
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        self.waitUntil { self.made.count == 1 }
        XCTAssertEqual(self.makeRoutes, [.system("ru"), .pack(self.enru, languages: ["ru"])])
        XCTAssertEqual(self.notMade, ["ru"])
        XCTAssertEqual(self.queue.sync { coordinator.confirmedLanguage }, "ru")
        XCTAssertEqual(self.queue.sync { coordinator.language }, "ru")
        XCTAssertEqual(self.confirmed, [])
    }
}
