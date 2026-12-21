import Foundation
import Metal
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// What the GPU tests share: the packs, the shader library, models, encoders, a file pass's words.
enum GPUTestSupport {
    /// Every Zipformer pack in tinyasr's `models` (the server's): the GPU's encoder is a Zipformer2's.
    static let packs = TestResources.packNames + ["ar", "id-ms", "fr-de", "hi-mr-ur", "pl-cs-sk", "tr-az", "zh"]

    /// The Zapformer packs (tinyasr 9, `arch` 1), which tinyasr always encodes itself.
    static let zapformerPacks = ["bg-sr-hr-bs-sl-mk", "he", "ja", "kk-ky", "ko", "nl-sv-no-da-is-af", "vi"]

    /// A language each pack writes (`fr-de`, `ar`, `id-ms` and the packs of tinyasr 9 have no English).
    static let packLanguage: [String: String] = [
        "en-ru-uk": "en", "en-es-it-pt": "es", "uz": "uz", "en-fa": "fa", "en-km": "km", "ar": "ar", "id-ms": "id", "fr-de": "fr",
        "hi-mr-ur": "hi", "pl-cs-sk": "pl", "tr-az": "tr", "zh": "zh"
    ]

    /// The engine's clips, each with its language.
    static let clips: [(name: String, language: String)] = [
        ("en.wav", "en"), ("en-short.wav", "en"), ("en-phrase.wav", "en"), ("en-talk.wav", "en"),
        ("ru.wav", "ru"), ("ru-long.wav", "ru"), ("ru-talk.wav", "ru"),
        ("uk.wav", "uk"), ("pt.wav", "pt")
    ]

    static var libraryURL: URL {
        return TestResources.url("submodules/TelegramUI/Components/Chat/ChatInputDictationGPU/TinyASRGPU.metallib")
    }

    static func device() throws -> MTLDevice {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        XCTAssertTrue(TinyASRGPUSupport.isSupported(device: device), "this Mac's GPU runs the encoder")
        return device
    }

    /// The encoder frames `frames` fbank frames give (tinyasr's `max_frames`).
    static func encoderFrames(_ frames: Int) -> Int {
        guard frames >= 16 else {
            return 0
        }
        return ((((frames - 2) - 3) / 2 + 1 - 2) + 1) / 2
    }

    private static var loaded: [String: TinyASRModels] = [:]

    static func models(_ pack: String) throws -> TinyASRModels {
        if let models = GPUTestSupport.loaded[pack] {
            return models
        }
        let models = try TinyASRModels(asr: try Data(contentsOf: TestResources.modelURL("\(pack).tzf")), vad: try Data(contentsOf: TestResources.voiceActivityModelURL), threads: 2)
        GPUTestSupport.loaded[pack] = models
        return models
    }

    /// A GPU encoder for `pack` whose first call waits as long as the build takes (a slow build under load must not
    /// turn into CPU calls).
    static func encoder(_ pack: String, buildDelay: TimeInterval = 0, waitBound: TimeInterval = 120) throws -> TinyASRGPUEncoder {
        let encoder = try XCTUnwrap(TinyASRGPUEncoder.make(packURL: TestResources.modelURL("\(pack).tzf"), libraryURL: GPUTestSupport.libraryURL, buildDelay: buildDelay, log: { print("[gpu] \($0)") }))
        encoder.waitBound = waitBound
        return encoder
    }

    /// A whole-file pass's words (beam 4, one language).
    static func words(_ models: TinyASRModels, _ samples: [Float], _ language: String, encoder: TinyASRHostEncoder? = nil) throws -> [String] {
        let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: [language], beam: 4, encoder: encoder))
        var words: [String] = []
        while let piece = file.next() {
            words += piece.map { $0.text }
        }
        if let line = file.encoderLog {
            print("[gpu] \(line)")
        }
        return words
    }

    /// Word-level edit distance.
    static func edits(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty else {
            return b.count
        }
        var row = Array(0 ... b.count)
        for i in 1 ... a.count {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }

    static func cosine(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for (x, y) in zip(a, b) {
            dot += x * y
            na += x * x
            nb += y * y
        }
        if na < 1e-12 && nb < 1e-12 {
            return 1
        }
        return dot / (na.squareRoot() * nb.squareRoot() + 1e-12)
    }
}

/// Forwards every call to an encoder (or answers 0 without one) and keeps it: features, frames, language, answer,
/// output, when it started. Its lock is held across the forward and `afterCall`, so calls from a file's two threads
/// are recorded in the order they ran.
final class RecordingEncoder: TinyASRHostEncoder {
    struct Call {
        let features: [Float]
        let frames: Int
        let language: Int
        let te: Int
        let width: Int
        let output: [Float]
        let start: TimeInterval
    }

    let inner: TinyASRHostEncoder?
    let origin: CFAbsoluteTime
    let keepsData: Bool
    var afterCall: ((Int) -> Void)?
    private let lock = NSLock()
    private var recorded: [Call] = []

    init(_ inner: TinyASRHostEncoder?, origin: CFAbsoluteTime = CFAbsoluteTimeGetCurrent(), keepsData: Bool = false) {
        self.inner = inner
        self.origin = origin
        self.keepsData = keepsData
    }

    var calls: [Call] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.recorded
    }

    func beginPass(maxFrames: Int) {
        self.inner?.beginPass(maxFrames: maxFrames)
    }

    func encode(features: UnsafePointer<Float>, frames: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let start = CFAbsoluteTimeGetCurrent() - self.origin
        let te = self.inner?.encode(features: features, frames: frames, language: language, output: output, capacity: capacity) ?? 0
        let width = capacity / max(GPUTestSupport.encoderFrames(frames), 1)
        self.recorded.append(Call(
            features: self.keepsData ? Array(UnsafeBufferPointer(start: features, count: frames * 80)) : [],
            frames: frames, language: language, te: te, width: width,
            output: self.keepsData && te > 0 ? Array(UnsafeBufferPointer(start: output, count: te * width)) : [],
            start: start))
        self.afterCall?(self.recorded.count - 1)
        return te
    }

    func endPass() -> String {
        return self.inner?.endPass() ?? ""
    }
}
