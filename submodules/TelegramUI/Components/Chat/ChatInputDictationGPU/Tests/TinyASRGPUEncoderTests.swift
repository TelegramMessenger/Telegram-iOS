import Foundation
import Metal
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// The GPU encoder on this Mac's GPU in tinyasr's file passes, with the real packs, against the app's CPU path (its
/// int8 kernels). Its frames against tinyasr's own float encoder: `Float/TinyASRGPUEncoderFloatTests`.
final class TinyASRGPUEncoderTests: XCTestCase {
    override func tearDown() {
        TinyASRGPUEncoder.isAppInFront = true
        unsetenv("TINYASR_FILE_SERIAL")
        super.tearDown()
    }

    /// The engine's clips and talks: the words with the GPU's encoder are the CPU's, but for at most 1% of them.
    func testTheGPUPathWritesNearlyTheCPUsWords() throws {
        var edits = 0, total = 0
        for clip in GPUTestSupport.clips {
            let pack = try XCTUnwrap(TestResources.pack(for: clip.language)).name
            let models = try GPUTestSupport.models(pack)
            let samples = TestResources.clip(clip.name)
            let cpu = try GPUTestSupport.words(models, samples, clip.language)
            let recorder = RecordingEncoder(try GPUTestSupport.encoder(pack))
            let gpu = try GPUTestSupport.words(models, samples, clip.language, encoder: recorder)
            XCTAssertFalse(recorder.calls.isEmpty, clip.name)
            XCTAssertTrue(recorder.calls.allSatisfy { $0.te > 0 }, "\(clip.name): a call went to the CPU")
            let e = GPUTestSupport.edits(cpu, gpu)
            print("[gpu] \(clip.name): \(e) edits in \(cpu.count) words")
            if e > 0 {
                print("[gpu]   CPU: \(cpu.joined(separator: " "))\n[gpu]   GPU: \(gpu.joined(separator: " "))")
            }
            edits += e
            total += cpu.count
        }
        XCTAssertGreaterThan(total, 400)
        XCTAssertLessThanOrEqual(Double(edits), 0.01 * Double(total), "\(edits) edits in \(total) words")
    }

    func testADroppedFileReleasesTheScratch() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        var file = TinyASRFile(models: models, samples: TestResources.clip("ru-talk.wav"), languages: ["ru"], beam: 4, encoder: encoder)
        XCTAssertNotNil(file?.next())
        XCTAssertGreaterThan(encoder.scratchBytes, 0, "a pass under way holds a scratch")
        file = nil
        XCTAssertEqual(encoder.scratchBytes, 0)
    }

    func testTheScratchIsReleasedAfterEveryPass() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        for (clip, language) in [("en-talk.wav", "en"), ("ru.wav", "ru"), ("ru-talk.wav", "ru")] {
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: TestResources.clip(clip), languages: [language], beam: 4, encoder: encoder))
            XCTAssertNotNil(file.next(), clip)
            XCTAssertGreaterThan(encoder.scratchBytes, 0, "\(clip): mid-pass")
            while file.next() != nil {
            }
            XCTAssertEqual(encoder.scratchBytes, 0, "\(clip): after the pass")
            XCTAssertNotNil(file.encoderLog, clip)
        }
    }

    /// The app leaves the front after the pass's first call: every later call goes to the CPU, and the words stay the
    /// CPU's but for 1%. One piece at a time, so "after the flip" is well defined.
    func testLeavingTheFrontMidPassFallsBackToTheCPU() throws {
        setenv("TINYASR_FILE_SERIAL", "1", 1)
        let models = try GPUTestSupport.models("en-ru-uk")
        let samples = TestResources.clip("en-talk.wav")
        let cpu = try GPUTestSupport.words(models, samples, "en")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        let recorder = RecordingEncoder(encoder)
        recorder.afterCall = { index in
            if index == 0 {
                TinyASRGPUEncoder.isAppInFront = false
            }
        }
        let before = encoder.counters
        let gpu = try GPUTestSupport.words(models, samples, "en", encoder: recorder)
        let calls = recorder.calls
        XCTAssertGreaterThan(calls.count, 1)
        XCTAssertGreaterThan(calls[0].te, 0, "the first call ran on the GPU")
        XCTAssertTrue(calls.dropFirst().allSatisfy { $0.te == 0 }, "every call after the flip went to the CPU")
        XCTAssertEqual(encoder.counters.commandBuffers - before.commandBuffers, 1)
        XCTAssertLessThanOrEqual(Double(GPUTestSupport.edits(cpu, gpu)), 0.01 * Double(cpu.count))
    }

    /// The app leaves the front mid-pass: the scratch goes at once (a suspended app would keep it, up to ~95 MB, until
    /// the pass ends), and the pass goes on on the CPU (the review of the GPU encoder, M8).
    func testLeavingTheFrontLetsTheScratchGo() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        final class Seen: @unchecked Sendable {
            var scratchAtTheFlip: Int?
        }
        let seen = Seen()
        let recorder = RecordingEncoder(encoder)
        recorder.afterCall = { index in
            if index == 0 {
                XCTAssertGreaterThan(encoder.scratchBytes, 0, "the first call made the scratch")
                TinyASRGPUEncoder.isAppInFront = false
                seen.scratchAtTheFlip = encoder.scratchBytes
            }
        }
        _ = try GPUTestSupport.words(models, TestResources.clip("ru-talk.wav"), "ru", encoder: recorder)
        XCTAssertEqual(seen.scratchAtTheFlip, 0, "let go as the app left the front")
        XCTAssertGreaterThan(recorder.calls.count, 1)
        XCTAssertEqual(encoder.scratchBytes, 0)
    }

    /// A GPU answer with a value that isn't finite (fp16 activations out of range) is not handed to tinyasr: that call
    /// goes to the CPU, and the next one runs on the GPU again (the review of the GPU encoder, M6).
    func testANonFiniteOutputGoesToTheCPU() throws {
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        let frames = 400
        var output = [Float](repeating: 0, count: GPUTestSupport.encoderFrames(frames) * 512)
        func call(_ value: Float) -> Int {
            var features = [Float](repeating: value, count: frames * 80)
            return features.withUnsafeMutableBufferPointer { f in output.withUnsafeMutableBufferPointer { o in encoder.encode(features: f.baseAddress!, frames: frames, language: 0, output: o.baseAddress!, capacity: o.count) } }
        }
        encoder.beginPass(maxFrames: frames)
        let before = encoder.counters
        XCTAssertEqual(call(1e30), 0, "features far out of range overflow fp16")
        XCTAssertEqual(encoder.counters.fallbacks, before.fallbacks + 1)
        XCTAssertEqual(encoder.counters.commandBuffers, before.commandBuffers + 1, "the GPU ran it")
        let te = call(-10)
        XCTAssertEqual(te, GPUTestSupport.encoderFrames(frames), "the next call on the GPU")
        XCTAssertTrue(output.prefix(te * 512).allSatisfy { $0.isFinite })
        _ = encoder.endPass()
    }

    /// A pass's weights expanded to fp16 once, at its first call (`expandsWeights`, the default), instead of before each
    /// product: every frame is the codes' to the bit (the same `dequant_w` writes them), the expanded weights live in
    /// the pass's scratch, and they go with it.
    func testWeightsExpandedForThePassWriteTheCodesFrames() throws {
        let expanded = try GPUTestSupport.encoder("en-ru-uk")
        let codes = try GPUTestSupport.encoder("en-ru-uk")
        XCTAssertFalse(codes.expandsWeights, "off by default (the user, 2026-12-04: the memory)")
        expanded.expandsWeights = true
        var state: UInt32 = 7
        for frames in [100, 437, 1024, 2400] {
            // fbank-like values: speech's log-mel range
            var features = (0 ..< frames * 80).map { _ -> Float in
                state = state &* 1664525 &+ 1013904223
                return Float(state >> 8) / Float(1 << 24) * 8.0 - 6.0
            }
            func run(_ encoder: TinyASRGPUEncoder) -> [Float] {
                var output = [Float](repeating: .nan, count: GPUTestSupport.encoderFrames(frames) * 512)
                let te = features.withUnsafeMutableBufferPointer { f in output.withUnsafeMutableBufferPointer { o in encoder.encode(features: f.baseAddress!, frames: frames, language: 1, output: o.baseAddress!, capacity: o.count) } }
                XCTAssertEqual(te, GPUTestSupport.encoderFrames(frames), "\(frames) frames")
                return Array(output.prefix(te * 512))
            }
            expanded.beginPass(maxFrames: 2400)
            codes.beginPass(maxFrames: 2400)
            let a = run(expanded), b = run(codes)
            XCTAssertEqual(a.map(\.bitPattern), b.map(\.bitPattern), "\(frames) frames: the same to the bit")
            XCTAssertGreaterThan(expanded.scratchBytes, codes.scratchBytes + 50 << 20, "the expanded weights are in the scratch")
            // a second call of the pass reads what the first expanded
            XCTAssertEqual(run(expanded).map(\.bitPattern), b.map(\.bitPattern), "\(frames) frames, again")
            _ = expanded.endPass()
            _ = codes.endPass()
            XCTAssertEqual(expanded.scratchBytes, 0, "the expanded weights go with the scratch")
        }
    }

    /// A busy period's scratch (with the weights expanded into it when asked) is made as the pass begins, in the
    /// background, so a message's first call (after tinylid's verdict) doesn't make it; the calls' frames are the codes'
    /// to the bit, and it goes when the pass ends.
    func testABeginningPassPreparesTheScratchBeforeTheFirstCall() throws {
        let prepared = try GPUTestSupport.encoder("en-ru-uk")
        prepared.expandsWeights = true
        let codes = try GPUTestSupport.encoder("en-ru-uk")
        let frames = 1024
        prepared.beginPass(maxFrames: 2400)
        let deadline = Date(timeIntervalSinceNow: 10.0)
        while prepared.scratchBytes == 0 && Date() < deadline {
            usleep(5_000)
        }
        XCTAssertGreaterThan(prepared.scratchBytes, 150 << 20, "made before any call, with the expanded weights")
        XCTAssertEqual(prepared.counters.commandBuffers, 0, "no call has run")
        var state: UInt32 = 11
        var features = (0 ..< frames * 80).map { _ -> Float in
            state = state &* 1664525 &+ 1013904223
            return Float(state >> 8) / Float(1 << 24) * 8.0 - 6.0
        }
        func run(_ encoder: TinyASRGPUEncoder) -> [UInt32] {
            var output = [Float](repeating: .nan, count: GPUTestSupport.encoderFrames(frames) * 512)
            let te = features.withUnsafeMutableBufferPointer { f in output.withUnsafeMutableBufferPointer { o in encoder.encode(features: f.baseAddress!, frames: frames, language: 1, output: o.baseAddress!, capacity: o.count) } }
            XCTAssertEqual(te, GPUTestSupport.encoderFrames(frames))
            return output.prefix(te * 512).map(\.bitPattern)
        }
        codes.beginPass(maxFrames: 2400)
        XCTAssertEqual(run(prepared), run(codes))
        _ = prepared.endPass()
        _ = codes.endPass()
        XCTAssertEqual(prepared.scratchBytes, 0)
    }

    /// Never in front: the words are exactly the CPU's and the GPU is never given work.
    func testOutOfFrontFromTheStartWritesTheCPUsWords() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let samples = TestResources.clip("ru-talk.wav")
        let cpu = try GPUTestSupport.words(models, samples, "ru")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        TinyASRGPUEncoder.isAppInFront = false
        let recorder = RecordingEncoder(encoder)
        let gpu = try GPUTestSupport.words(models, samples, "ru", encoder: recorder)
        XCTAssertEqual(gpu, cpu)
        XCTAssertFalse(recorder.calls.isEmpty)
        XCTAssertTrue(recorder.calls.allSatisfy { $0.te == 0 })
        XCTAssertEqual(encoder.counters.commandBuffers, 0)
        XCTAssertEqual(encoder.scratchBytes, 0)
    }

    /// Two files on two threads, one encoder: each is written exactly as it is alone on the GPU (nothing leaks between
    /// them), both within 1% of the CPU's words, and the scratch goes after both.
    func testTwoPassesAtOnceShareTheEncoder() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let inputs: [(String, String)] = [("en-talk.wav", "en"), ("ru-talk.wav", "ru")]
        let samples = inputs.map { TestResources.clip($0.0) }
        let cpu = try inputs.indices.map { try GPUTestSupport.words(models, samples[$0], inputs[$0].1) }
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        let alone = try inputs.indices.map { try GPUTestSupport.words(models, samples[$0], inputs[$0].1, encoder: encoder) }
        final class Results: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var words: [[String]?] = [nil, nil]
            private(set) var recorders: [RecordingEncoder?] = [nil, nil]

            func set(_ i: Int, _ words: [String]?, _ recorder: RecordingEncoder) {
                self.lock.lock()
                self.words[i] = words
                self.recorders[i] = recorder
                self.lock.unlock()
            }
        }
        let results = Results()
        DispatchQueue.concurrentPerform(iterations: 2) { i in
            let recorder = RecordingEncoder(encoder)
            let words = try? GPUTestSupport.words(models, samples[i], inputs[i].1, encoder: recorder)
            results.set(i, words, recorder)
        }
        var edits = 0, total = 0
        for i in 0 ..< 2 {
            let words = try XCTUnwrap(results.words[i], inputs[i].0)
            let calls = try XCTUnwrap(results.recorders[i]).calls
            XCTAssertFalse(calls.isEmpty, inputs[i].0)
            XCTAssertTrue(calls.allSatisfy { $0.te > 0 }, "\(inputs[i].0): a call went to the CPU")
            XCTAssertEqual(words, alone[i], "\(inputs[i].0): as written alone")
            edits += GPUTestSupport.edits(cpu[i], words)
            total += cpu[i].count
        }
        XCTAssertLessThanOrEqual(Double(edits), 0.01 * Double(total), "\(edits) edits in \(total) words")
        XCTAssertEqual(encoder.scratchBytes, 0)
    }

    /// The build takes 0.5 s and the first call does not wait: the calls that start in that time go to the CPU; a
    /// later pass, whose first call waits, runs on the GPU.
    func testAnEncoderNotReadyInTimeLeavesTheCallToTheCPU() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let samples = TestResources.clip("en-talk.wav")
        let origin = CFAbsoluteTimeGetCurrent()
        let encoder = try GPUTestSupport.encoder("en-ru-uk", buildDelay: 0.5, waitBound: 0)
        let early = RecordingEncoder(encoder, origin: origin)
        _ = try GPUTestSupport.words(models, samples, "en", encoder: early)
        let inTheDelay = early.calls.filter { $0.start < 0.5 }
        XCTAssertFalse(inTheDelay.isEmpty, "a call started while the encoder was building")
        XCTAssertTrue(inTheDelay.allSatisfy { $0.te == 0 }, "calls before the build is done go to the CPU")
        encoder.waitBound = 120
        let later = RecordingEncoder(encoder)
        _ = try GPUTestSupport.words(models, samples, "en", encoder: later)
        XCTAssertFalse(later.calls.isEmpty)
        XCTAssertTrue(later.calls.allSatisfy { $0.te > 0 }, "once built, the calls run on the GPU")
    }

    /// 0.1 s and 5 s of zeros: nothing breaks, and tinyasr never hands the GPU fewer than 16 frames; nor does a direct
    /// call that short reach it.
    func testTinyAndSilentAudio() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let encoder = try GPUTestSupport.encoder("en-ru-uk")
        for count in [1600, 80000] {
            let recorder = RecordingEncoder(encoder)
            let words = try GPUTestSupport.words(models, [Float](repeating: 0, count: count), "en", encoder: recorder)
            XCTAssertTrue(words.isEmpty, "\(count) samples of zeros")
            XCTAssertTrue(recorder.calls.allSatisfy { $0.frames >= 16 }, "\(count) samples of zeros")
        }
        let before = encoder.counters
        var features = [Float](repeating: -10, count: 15 * 80)
        var output = [Float](repeating: 0, count: 512 * 8)
        encoder.beginPass(maxFrames: 15)
        let te = features.withUnsafeMutableBufferPointer { f in output.withUnsafeMutableBufferPointer { o in encoder.encode(features: f.baseAddress!, frames: 15, language: 0, output: o.baseAddress!, capacity: o.count) } }
        _ = encoder.endPass()
        XCTAssertEqual(te, 0)
        XCTAssertEqual(encoder.counters.commandBuffers, before.commandBuffers)
        XCTAssertEqual(encoder.scratchBytes, 0)
    }

    /// A pack the GPU can't build from (cut short): every call goes to the CPU, so the words are the CPU's.
    func testABrokenPackLeavesEveryCallToTheCPU() throws {
        let models = try GPUTestSupport.models("en-ru-uk")
        let data = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let broken = FileManager.default.temporaryDirectory.appendingPathComponent("broken-\(UUID().uuidString).tzf")
        try data.prefix(data.count / 2).write(to: broken)
        defer {
            try? FileManager.default.removeItem(at: broken)
        }
        let encoder = try XCTUnwrap(TinyASRGPUEncoder.make(packURL: broken, libraryURL: GPUTestSupport.libraryURL, log: { print("[gpu] \($0)") }))
        encoder.waitBound = 120
        let samples = TestResources.clip("ru.wav")
        let recorder = RecordingEncoder(encoder)
        let gpu = try GPUTestSupport.words(models, samples, "ru", encoder: recorder)
        XCTAssertEqual(gpu, try GPUTestSupport.words(models, samples, "ru"))
        XCTAssertFalse(recorder.calls.isEmpty)
        XCTAssertTrue(recorder.calls.allSatisfy { $0.te == 0 })
        XCTAssertEqual(encoder.counters.commandBuffers, 0)
    }

    /// A Zapformer pack (tinyasr 9's `arch` 1: Hebrew, Japanese, Korean, Vietnamese…) is another encoder than the one the
    /// GPU runs: its build is refused for that reason, and tinyasr never asks the host for one of its calls, so a file
    /// pass with the GPU encoder is tinyasr's own, word for word.
    func testAZapformerPackIsEncodedByTinyASR() throws {
        let pack = "kk-ky"
        XCTAssertTrue(GPUTestSupport.zapformerPacks.contains(pack))
        let built = self.expectation(description: "the build's answer")
        let lock = NSLock()
        var lines: [String] = []
        let encoder = try XCTUnwrap(TinyASRGPUEncoder.make(packURL: TestResources.modelURL("\(pack).tzf"), libraryURL: GPUTestSupport.libraryURL, log: { line in
            print("[gpu] \(line)")
            lock.lock()
            lines.append(line)
            lock.unlock()
            if line.hasPrefix("gpu encoder") {
                built.fulfill()
            }
        }))
        encoder.waitBound = 120
        self.wait(for: [built], timeout: 120)
        lock.lock()
        let logged = lines
        lock.unlock()
        XCTAssertTrue(logged.contains(where: { $0.contains("build failed") && $0.contains("Zapformer") }), "\(logged)")
        let models = try GPUTestSupport.models(pack)
        let samples = TestResources.clip("ru.wav")
        let recorder = RecordingEncoder(encoder)
        let words = try GPUTestSupport.words(models, samples, "kk", encoder: recorder)
        XCTAssertFalse(words.isEmpty)
        XCTAssertEqual(words, try GPUTestSupport.words(models, samples, "kk"))
        XCTAssertTrue(recorder.calls.isEmpty, "tinyasr asked the host for \(recorder.calls.count) call(s)")
        XCTAssertEqual(encoder.counters.commandBuffers, 0)
    }

    func testMissingLibraryMakesNoEncoder() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("no-such-\(UUID().uuidString).metallib")
        XCTAssertNil(TinyASRGPUEncoder.make(packURL: TestResources.modelURL("en-ru-uk.tzf"), libraryURL: missing, log: { _ in }))
    }
}
