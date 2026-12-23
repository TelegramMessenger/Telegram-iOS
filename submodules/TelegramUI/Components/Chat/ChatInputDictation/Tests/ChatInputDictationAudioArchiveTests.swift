import XCTest
import AVFoundation
import SwiftSignalKit
@testable import ChatInputDictation

/// Debug Settings ▸ "Record Dictation Audio" (the user, 2026-11-26): the full audio of the last 3 dictations into the
/// text field, rotating, as the engine's replay clips are (16 kHz mono 16-bit WAV, `Tests/Clips`), each with a note.
final class ChatInputDictationAudioArchiveTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        self.folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dictation-audio-tests-\(UUID().uuidString)")
        self.suiteName = "dictation-audio-tests-\(UUID().uuidString)"
        self.defaults = UserDefaults(suiteName: self.suiteName)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.folder)
        self.defaults.removePersistentDomain(forName: self.suiteName)
        super.tearDown()
    }

    private func makeArchive(enabled: Bool = true) -> ChatInputDictationAudioArchive {
        let archive = ChatInputDictationAudioArchive(folder: self.folder, defaults: self.defaults)
        archive.isEnabled = enabled
        return archive
    }

    private func recording(_ samples: [Float], log: [String] = []) -> ChatInputDictationAudioRecording {
        let recording = ChatInputDictationAudioRecording(header: ["header line"])
        recording.append(samples, isLive: true)
        for line in log {
            recording.log(line)
        }
        return recording
    }

    private func files(_ archive: ChatInputDictationAudioArchive) -> [URL] {
        var result: [URL] = []
        let done = expectation(description: "listed")
        archive.withRecordings { urls in
            result = urls
            done.fulfill()
        }
        wait(for: [done], timeout: 10.0)
        return result
    }

    private func date(_ seconds: TimeInterval) -> Date {
        return Date(timeIntervalSince1970: 1_800_000_000 + seconds)
    }

    /// What the recognizer heard comes back sample for sample from a file `ChatInputDictationClipAudioSource` (and
    /// `TestResources.clip`) can play: 16 kHz, mono. Every value the tap hands over is an Int16 over 32768.
    func testARecordingReadsBackAsTheSamplesItHeard() throws {
        let archive = self.makeArchive()
        let heard: [Float] = [0, 1, -1, 16384, -16384, 32767, -32768, 12345, -7].map { Float($0) / 32768.0 }
        archive.store(self.recording(heard), outcome: "finished", take: "take-a", date: self.date(0))
        let wav = try XCTUnwrap(self.files(archive).first(where: { $0.pathExtension == "wav" }))

        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
        XCTAssertEqual(file.processingFormat.sampleRate, 16000.0)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        XCTAssertEqual(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int, 16)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        XCTAssertEqual(Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))), heard)
    }

    /// A value over full scale (never from the tap) is clipped, not wrapped round.
    func testASampleOverFullScaleIsClipped() throws {
        let archive = self.makeArchive()
        archive.store(self.recording([1.0, 2.0, -2.0]), outcome: "finished", take: "take-a", date: self.date(0))
        let wav = try XCTUnwrap(self.files(archive).first(where: { $0.pathExtension == "wav" }))
        let data = try Data(contentsOf: wav)
        XCTAssertEqual(data.count, 44 + 6)
        let samples = data.subdata(in: 44 ..< data.count).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }.map { Int16(littleEndian: $0) }
        XCTAssertEqual(samples, [32767, 32767, -32768])
    }

    /// Four dictations keep the newest three, each with its note.
    func testOnlyTheLastThreeDictationsAreKept() throws {
        let archive = self.makeArchive()
        for index in 0 ..< 4 {
            archive.store(self.recording([Float(index) / 32768.0], log: ["line of \(index)"]), outcome: "outcome \(index)", take: "take-\(index)", date: self.date(TimeInterval(index)))
        }
        let urls = self.files(archive)
        XCTAssertEqual(urls.filter { $0.pathExtension == "wav" }.count, 3)
        let notes = try urls.filter { $0.pathExtension == "txt" }.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertEqual(notes.count, 3)
        XCTAssertFalse(notes.contains(where: { $0.contains("outcome 0") }))
        for index in 1 ..< 4 {
            XCTAssertEqual(notes.filter { $0.contains("outcome \(index)") && $0.contains("line of \(index)") && $0.contains("header line") }.count, 1)
        }
    }

    /// The live card's sessions of one recording (a language change, a resume after a pause) are one take: one slot,
    /// each session's audio and note kept in it (a later session may not hear all of what an earlier one did: the tap
    /// keeps the last 150 s, and a trim cuts it), and the take goes as a whole when it is rotated out.
    func testTheSessionsOfATakeShareOneSlotAndAreAllKept() throws {
        let archive = self.makeArchive()
        archive.store(self.recording([1.0 / 32768.0], log: ["first session"]), outcome: "cancelled", take: "take-a", date: self.date(0))
        archive.store(self.recording([2.0 / 32768.0, 3.0 / 32768.0], log: ["second session"]), outcome: "finished", take: "take-a", date: self.date(1))
        archive.store(self.recording([4.0 / 32768.0, 4.0 / 32768.0, 4.0 / 32768.0]), outcome: "take b", take: "take-b", date: self.date(2))
        archive.store(self.recording([5.0 / 32768.0, 5.0 / 32768.0, 5.0 / 32768.0, 5.0 / 32768.0]), outcome: "take c", take: "take-c", date: self.date(3))

        var urls = self.files(archive)
        let sizes = try urls.filter { $0.pathExtension == "wav" }.map { try Data(contentsOf: $0).count }.sorted()
        XCTAssertEqual(sizes, [44 + 2, 44 + 4, 44 + 6, 44 + 8])
        let notes = try urls.filter { $0.pathExtension == "txt" }.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertEqual(notes.filter { $0.contains("first session") }.count, 1)
        XCTAssertEqual(notes.filter { $0.contains("second session") }.count, 1)
        // "Send Dictation Audio (3)": dictations, not sessions.
        var count: Int?
        archive.state.start(next: { state in
            count = state.count
        }).dispose()
        XCTAssertEqual(count, 3)

        // A fourth take: take-a goes, both its sessions.
        archive.store(self.recording([6.0 / 32768.0]), outcome: "take d", take: "take-d", date: self.date(4))
        urls = self.files(archive)
        let remaining = try urls.filter { $0.pathExtension == "txt" }.map { try String(contentsOf: $0, encoding: .utf8) }
        XCTAssertEqual(remaining.count, 3)
        XCTAssertFalse(remaining.contains(where: { $0.contains("first session") || $0.contains("second session") }))
    }

    /// Turned off, nothing more is kept; what was kept stays, to be sent (three rotating slots: turning it off keeps a
    /// bad dictation from being rotated out).
    func testTurnedOffNothingMoreIsKeptAndWhatWasKeptStays() {
        let archive = self.makeArchive()
        archive.store(self.recording([0.0]), outcome: "kept", take: "take-a", date: self.date(0))
        archive.isEnabled = false
        archive.store(self.recording([0.0]), outcome: "not kept", take: "take-b", date: self.date(1))
        XCTAssertEqual(self.files(archive).filter { $0.pathExtension == "wav" }.count, 1)
        XCTAssertFalse(ChatInputDictationAudioArchive(folder: self.folder, defaults: self.defaults).isEnabled)
    }

    /// A dictation that heard nothing (it ended before its models were in) takes no slot.
    func testADictationWithoutAudioIsNotKept() {
        let archive = self.makeArchive()
        archive.store(self.recording([0.0]), outcome: "kept", take: "take-a", date: self.date(0))
        archive.store(self.recording([]), outcome: "no audio", take: "take-b", date: self.date(1))
        XCTAssertEqual(self.files(archive).filter { $0.pathExtension == "wav" }.count, 1)
    }

    /// Debug Settings' rows follow the switch and the count.
    func testTheStateFollowsTheSwitchAndTheCount() {
        let archive = self.makeArchive()
        var states: [ChatInputDictationAudioArchive.State] = []
        let disposable = archive.state.start(next: { state in
            states.append(state)
        })
        archive.store(self.recording([0.0]), outcome: "kept", take: "take-a", date: self.date(0))
        _ = self.files(archive)
        archive.isEnabled = false
        _ = self.files(archive)
        disposable.dispose()
        XCTAssertEqual(states.last, ChatInputDictationAudioArchive.State(isEnabled: false, count: 1))
        XCTAssertTrue(states.contains(ChatInputDictationAudioArchive.State(isEnabled: true, count: 1)))
    }

    /// The note: the session's header, its log lines with when they came (in the audio heard so far), and the outcome.
    func testTheNoteHasTheHeaderTheLogAndTheOutcome() {
        let recording = ChatInputDictationAudioRecording(header: ["candidates en, ru"])
        recording.append([Float](repeating: 0.0, count: 8000), isLive: false)
        recording.log("route en: tinyasr en-ru-uk")
        recording.append([Float](repeating: 0.0, count: 8000), isLive: true)
        let note = recording.note(outcome: "finished (ru): привет")
        XCTAssertTrue(note.contains("candidates en, ru"))
        XCTAssertTrue(note.contains("audio 0.50 s"))
        XCTAssertTrue(note.contains("route en: tinyasr en-ru-uk"))
        XCTAssertTrue(note.contains("1.00 s"))
        XCTAssertTrue(note.contains("0.50 s replayed"))
        XCTAssertTrue(note.contains("finished (ru): привет"))
    }
}
