import Foundation
import XCTest
import ChatInputDictationEngine

/// The one-at-a-time queue of message transcriptions, with a fake work the test finishes by hand.
final class MessageTranscriptionSchedulerTests: XCTestCase {
    private final class Fake {
        var started: [String] = []
        var cancelled: [String] = []
        var updates: [String: (String) -> Void] = [:]
        var completions: [String: (MessageTranscriber.Outcome) -> Void] = [:]
        var stored: [(String, String, Bool)] = []
        var storedWords: [[TinyASRWord]] = []
        var servers: [String] = []
        /// Whether the server path takes a message (the bubble's trial check, in the app).
        var serverAllowed = true
    }

    private let queue = DispatchQueue(label: "MessageTranscriptionSchedulerTests")
    private let fake = Fake()

    private func makeScheduler() -> MessageTranscriptionScheduler<String> {
        let fake = self.fake
        return MessageTranscriptionScheduler<String>(queue: self.queue, work: { key, update, completion in
            fake.started.append(key)
            fake.updates[key] = update
            fake.completions[key] = completion
            return {
                fake.cancelled.append(key)
            }
        }, store: { key, text, words, isFinal in
            fake.stored.append((key, text, isFinal))
            fake.storedWords.append(words)
        }, server: { key in
            guard fake.serverAllowed else {
                return false
            }
            fake.servers.append(key)
            return true
        })
    }

    /// Lets the scheduler's hops onto its queue run.
    private func drain() {
        self.queue.sync {
        }
    }

    func testJobsRunOneAtATimeInOrder() {
        let scheduler = self.makeScheduler()
        var outcomes: [String: MessageTranscriptionScheduler<String>.Outcome] = [:]
        self.queue.sync {
            scheduler.request("a", outcome: { outcomes["a"] = $0 })
            scheduler.request("b", outcome: { outcomes["b"] = $0 })
        }
        XCTAssertEqual(self.queue.sync { scheduler.runningKey }, "a")
        XCTAssertEqual(self.queue.sync { scheduler.queuedKeys }, ["b"])
        XCTAssertEqual(self.fake.started, ["a"])
        self.fake.completions["a"]?(.transcribed(language: "ru", text: "привет", words: []))
        self.drain()
        XCTAssertEqual(self.queue.sync { scheduler.runningKey }, "b")
        XCTAssertEqual(self.fake.started, ["a", "b"])
        XCTAssertEqual(self.queue.sync { outcomes["a"] }, .local)
    }

    /// A video message's bubble has two nodes with a Transcribe button each: both asking runs one job.
    func testASecondRequestJoinsTheRunningJob() {
        let scheduler = self.makeScheduler()
        var outcomes: [MessageTranscriptionScheduler<String>.Outcome] = []
        self.queue.sync {
            scheduler.request("a", outcome: { outcomes.append($0) })
            scheduler.request("a", outcome: { outcomes.append($0) })
        }
        XCTAssertEqual(self.fake.started, ["a"])
        self.fake.completions["a"]?(.transcribed(language: "en", text: "hello", words: []))
        self.drain()
        XCTAssertEqual(self.queue.sync { outcomes }, [.local, .local])
        XCTAssertEqual(self.fake.started, ["a"])
    }

    func testUpdatesAreStoredThenTheFinalText() {
        let scheduler = self.makeScheduler()
        self.queue.sync {
            scheduler.request("a", outcome: { _ in })
        }
        self.fake.updates["a"]?("x")
        self.drain()
        self.fake.completions["a"]?(.transcribed(language: "en", text: "x y", words: [TinyASRWord(text: "x", start: 0.0, end: 0.2), TinyASRWord(text: "y", start: 0.3, end: 0.5)]))
        self.drain()
        XCTAssertEqual(self.fake.stored.map { "\($0.0) \($0.1) \($0.2)" }, ["a x false", "a x y true"])
        // The final text comes with its words; partial text without.
        XCTAssertEqual(self.fake.storedWords.map(\.count), [0, 2])
    }

    func testServerRouteHandsOver() {
        let scheduler = self.makeScheduler()
        var outcome: MessageTranscriptionScheduler<String>.Outcome?
        self.queue.sync {
            scheduler.request("a", outcome: { outcome = $0 })
        }
        self.fake.completions["a"]?(.server(.otherLanguage("de")))
        self.drain()
        XCTAssertEqual(self.fake.servers, ["a"])
        XCTAssertEqual(self.queue.sync { outcome }, .server)
        XCTAssertTrue(self.fake.stored.isEmpty)
    }

    /// Without Premium, the server fallback first passes the trial check the Transcribe button used to run; when it
    /// refuses (no trial left: it shows the note or the Premium offer itself), nothing is sent and the job ends as
    /// cancelled, so the bubble shows no server-transcription note on top.
    func testARefusedServerFallbackIsCancelled() {
        self.fake.serverAllowed = false
        let scheduler = self.makeScheduler()
        var outcome: MessageTranscriptionScheduler<String>.Outcome?
        self.queue.sync {
            scheduler.request("a", outcome: { outcome = $0 })
        }
        self.fake.completions["a"]?(.server(.otherLanguage("de")))
        self.drain()
        XCTAssertEqual(self.fake.servers, [])
        XCTAssertEqual(self.queue.sync { outcome }, .cancelled)
        XCTAssertTrue(self.fake.stored.isEmpty)
    }

    func testADictationCancelsAndLaterRestartsTheRunningJob() {
        let scheduler = self.makeScheduler()
        var outcome: MessageTranscriptionScheduler<String>.Outcome?
        self.queue.sync {
            scheduler.request("a", outcome: { outcome = $0 })
            scheduler.setDictationActive(true)
        }
        XCTAssertEqual(self.fake.cancelled, ["a"])
        XCTAssertNil(self.queue.sync { scheduler.runningKey })
        XCTAssertNil(self.queue.sync { outcome }, "the requester still waits")
        self.queue.sync {
            scheduler.setDictationActive(false)
        }
        XCTAssertEqual(self.fake.started, ["a", "a"])
        self.fake.completions["a"]?(.transcribed(language: "ru", text: "да", words: []))
        self.drain()
        XCTAssertEqual(self.queue.sync { outcome }, .local)
    }

    func testNothingStartsDuringADictation() {
        let scheduler = self.makeScheduler()
        self.queue.sync {
            scheduler.setDictationActive(true)
            scheduler.request("a", outcome: { _ in })
        }
        XCTAssertEqual(self.fake.started, [])
        self.queue.sync {
            scheduler.setDictationActive(false)
        }
        XCTAssertEqual(self.fake.started, ["a"])
    }

    func testAMemoryWarningCancelsAndMovesOn() {
        let scheduler = self.makeScheduler()
        var outcomes: [String: MessageTranscriptionScheduler<String>.Outcome] = [:]
        self.queue.sync {
            scheduler.request("a", outcome: { outcomes["a"] = $0 })
            scheduler.request("b", outcome: { outcomes["b"] = $0 })
            scheduler.memoryWarning()
        }
        XCTAssertEqual(self.fake.cancelled, ["a"])
        XCTAssertEqual(self.queue.sync { outcomes["a"] }, .cancelled)
        XCTAssertEqual(self.queue.sync { scheduler.runningKey }, "b")
    }

    func testLateCallbacksOfACancelledRunAreIgnored() {
        let scheduler = self.makeScheduler()
        self.queue.sync {
            scheduler.request("a", outcome: { _ in })
        }
        let oldUpdate = self.fake.updates["a"]
        let oldCompletion = self.fake.completions["a"]
        self.queue.sync {
            scheduler.setDictationActive(true)
        }
        oldUpdate?("late")
        oldCompletion?(.cancelled)
        self.drain()
        XCTAssertTrue(self.fake.stored.isEmpty)
        XCTAssertEqual(self.queue.sync { scheduler.queuedKeys }, ["a"], "still waiting to restart")
    }

    /// The speech settings' switch decides (on by default without Premium), with the models and a device that runs
    /// tinyasr.
    func testGateFollowsTheSetting() {
        typealias Gate = LocalMessageTranscriptionGate
        XCTAssertTrue(Gate.isEnabled(setting: true, killswitchValue: nil, modelsAvailable: true, deviceSupported: true))
        XCTAssertFalse(Gate.isEnabled(setting: false, killswitchValue: nil, modelsAvailable: true, deviceSupported: true))
        XCTAssertFalse(Gate.isEnabled(setting: true, killswitchValue: nil, modelsAvailable: false, deviceSupported: true))
        XCTAssertFalse(Gate.isEnabled(setting: true, killswitchValue: nil, modelsAvailable: true, deviceSupported: false))
        XCTAssertEqual(Gate.maximumDuration, 300.0)
    }

    func testKillswitchWins() {
        XCTAssertFalse(LocalMessageTranscriptionGate.isEnabled(setting: true, killswitchValue: true, modelsAvailable: true, deviceSupported: true))
    }
}
