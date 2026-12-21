import Foundation
import XCTest
import ChatInputDictationEngine

/// Golden transcripts of the engine's clips, as tinyasr as pinned writes them (`529f4b1`, before the patches in
/// `third-party/tinyasr/patches/`; on the 2026-12-09 bump the patched build's `.file.txt` and `.stream.txt` were checked
/// to the byte against the unpatched library's, run alone): a whole-file pass's words with their times, and a live
/// stream's events on the frozen clock. The patch that keeps every word (`0002`) must keep these to the byte; patch `0003` changes a file's
/// pieces (25 s, 6 s of overlap after a cut at the cap, the search's bonus), so its files match these only under
/// `TINYASR_FILE_LEGACY=1` and match `<clip>.file25.txt` otherwise (live streams are unchanged).
/// `TINYASR_RECORD_GOLDENS=<absolute dir>` writes them there instead (and passes).
final class FileGoldenTests: XCTestCase {
    /// Every clip a pack of `TestResources.packNames` writes, with its language (the name's prefix); `de` and `ar`
    /// have no such pack.
    static let clips: [(name: String, language: String)] = [
        ("en.wav", "en"), ("en-short.wav", "en"), ("en-phrase.wav", "en"), ("en-talk.wav", "en"),
        ("ru.wav", "ru"), ("ru-long.wav", "ru"), ("ru-talk.wav", "ru"),
        ("uk.wav", "uk"), ("pt.wav", "pt")
    ]

    private var recordingFolder: URL? {
        return ProcessInfo.processInfo.environment["TINYASR_RECORD_GOLDENS"].map { URL(fileURLWithPath: $0) }
    }

    private func golden(_ name: String) -> String? {
        let url = TestResources.url("submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Tests/Goldens/\(name)")
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Compares `text` with the golden `name`, or records it when recording.
    private func check(_ text: String, golden name: String) throws {
        if let folder = self.recordingFolder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8)
            return
        }
        let expected = try XCTUnwrap(self.golden(name), "no golden \(name)")
        XCTAssertEqual(text, expected, name)
    }

    private static var loaded: [String: TinyASRModels] = [:]

    private func models(for language: String) throws -> TinyASRModels {
        let pack = try XCTUnwrap(TestResources.pack(for: language), language)
        if let models = FileGoldenTests.loaded[pack.name] {
            return models
        }
        let asr = try Data(contentsOf: TestResources.modelURL("\(pack.name).tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let models = try TinyASRModels(asr: asr, vad: vad, threads: 2)
        FileGoldenTests.loaded[pack.name] = models
        return models
    }

    /// A whole-file pass (beam 4, the clip's language alone): one line a word, `text<TAB>start<TAB>end`.
    static func fileText(_ models: TinyASRModels, samples: [Float], language: String) throws -> String {
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [language], beam: 4))
        var lines: [String] = []
        while let piece = file.next() {
            for word in piece {
                lines.append("\(word.text)\t\(word.start)\t\(word.end)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Under `TINYASR_FILE_LEGACY=1` (20 s pieces, no overlap, no bonus), a file is written as before the patches.
    func testFilesMatchTheGoldens() throws {
        setenv("TINYASR_FILE_LEGACY", "1", 1)
        defer { unsetenv("TINYASR_FILE_LEGACY") }
        for clip in FileGoldenTests.clips {
            let text = try FileGoldenTests.fileText(try self.models(for: clip.language), samples: TestResources.clip(clip.name), language: clip.language)
            XCTAssertGreaterThan(text.count, 10, clip.name)
            try self.check(text, golden: "\(clip.name).file.txt")
        }
    }

    /// A file as the patches write it: pieces up to 25 s, 6 s of overlap after a cut at the cap, the bonus.
    func testFilesMatchThe25sGoldens() throws {
        for clip in FileGoldenTests.clips {
            let text = try FileGoldenTests.fileText(try self.models(for: clip.language), samples: TestResources.clip(clip.name), language: clip.language)
            XCTAssertGreaterThan(text.count, 10, clip.name)
            try self.check(text, golden: "\(clip.name).file25.txt")
        }
    }

    /// A live stream (beam 4, the clip's language alone) on the frozen clock, which paces its re-decodes by the audio
    /// alone: every event, as the stream writes them, pushed 5120 samples at a time.
    func testFrozenStreamsMatchTheGoldens() throws {
        for clip in FileGoldenTests.clips {
            let samples = TestResources.clip(clip.name)
            let stream = try XCTUnwrap(TinyASRStream(models: try self.models(for: clip.language), languages: [clip.language], startLanguage: clip.language, beam: 4, clock: .frozen), clip.name)
            var events = ""
            var offset = 0
            while offset < samples.count {
                let end = min(offset + 5120, samples.count)
                events += stream.push(Array(samples[offset ..< end]))
                offset = end
            }
            events += stream.finish()
            XCTAssertTrue(events.contains("\"commit\""), clip.name)
            try self.check(events + "\n", golden: "\(clip.name).stream.txt")
        }
    }
}
