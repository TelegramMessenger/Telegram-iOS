import Foundation
import XCTest
import ChatInputDictationEngine

/// The test's data files: the models and the clips, from the test's runfiles.
enum TestResources {
    /// A workspace-relative path, in the runfiles: Bazel starts a test in `$TEST_SRCDIR/$TEST_WORKSPACE`.
    static func url(_ path: String) -> URL {
        let environment = ProcessInfo.processInfo.environment
        if let root = environment["TEST_SRCDIR"], let workspace = environment["TEST_WORKSPACE"] {
            return URL(fileURLWithPath: root).appendingPathComponent(workspace).appendingPathComponent(path)
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(path)
    }

    /// tinylid's model, gzipped in its submodule as the server serves it (since `dc720ee`), unzipped once per run.
    static var tinylidModelURL: URL {
        return TestResources.unzipped("tinylid.bin", from: "third-party/tinylid/tinylid/tinylid.bin.gz")
    }

    /// The server's packs (the same files as tinyasr's `models`) and the languages each record lists: a line's own
    /// languages only (English only `en-ru-uk`'s).
    static let packLanguages: [String: [String]] = [
        "en-ru-uk": ["en", "ru", "uk"],
        "en-es-it-pt": ["es", "it", "pt"],
        "uz": ["uz"],
        "en-fa": ["fa"],
        "en-km": ["km"]
    ]
    static let packNames = ["en-ru-uk", "en-es-it-pt", "uz", "en-fa", "en-km"]

    static func pack(_ name: String) -> TinyASRPack {
        return TinyASRPack(name: name, languages: TestResources.packLanguages[name] ?? [])
    }

    static var allPacks: [TinyASRPack] {
        return TestResources.packNames.map { TestResources.pack($0) }
    }

    /// The pack whose record lists `language`, as the catalog picks it.
    static func pack(for language: String) -> TinyASRPack? {
        return TestResources.allPacks.first(where: { $0.languages.contains(language) })
    }

    private static let unzipLock = NSLock()
    private static let unzippedFolder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-models-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// One of tinyasr's models ("en-ru-uk.tzf", "silero_vad.onnx"), gzipped in the submodule as the server serves it,
    /// unzipped with the app's own `Gunzip` once per test run.
    static func modelURL(_ fileName: String) -> URL {
        return TestResources.unzipped(fileName, from: "third-party/tinyasr/tinyasr/models/\(fileName).gz")
    }

    /// `path` (workspace-relative, gzipped) unzipped as `fileName` in the run's folder, once.
    private static func unzipped(_ fileName: String, from path: String) -> URL {
        TestResources.unzipLock.lock()
        defer {
            TestResources.unzipLock.unlock()
        }
        let destination = TestResources.unzippedFolder.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: destination.path) {
            let source = TestResources.url(path)
            do {
                try Gunzip.decompress(source, to: destination)
            } catch {
                XCTFail("can't unzip \(source.path): \(error)")
            }
        }
        return destination
    }

    static var voiceActivityModelURL: URL {
        return TestResources.modelURL("silero_vad.onnx")
    }

    /// A 16 kHz mono 16-bit WAV from `Tests/Clips`, as floats in -1...1.
    static func clip(_ name: String) -> [Float] {
        let url = TestResources.url("submodules/TelegramUI/Components/Chat/ChatInputDictationEngine/Tests/Clips/\(name)")
        guard let data = try? Data(contentsOf: url) else {
            XCTFail("no clip at \(url.path)")
            return []
        }
        return TestResources.samples(wav: data)
    }

    /// The `data` chunk of a 16 kHz mono PCM16 WAV.
    static func samples(wav data: Data) -> [Float] {
        let bytes = [UInt8](data)
        func u32(_ offset: Int) -> Int {
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16 | Int(bytes[offset + 3]) << 24
        }
        func u16(_ offset: Int) -> Int {
            return Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
        }
        guard bytes.count > 12, String(bytes: bytes[0 ..< 4], encoding: .ascii) == "RIFF", String(bytes: bytes[8 ..< 12], encoding: .ascii) == "WAVE" else {
            XCTFail("not a WAV")
            return []
        }
        var offset = 12
        // PCM16 (format 1) or Float32 (format 3, as FLEURS ships), 16 kHz mono.
        var bitsPerSample = 0
        while offset + 8 <= bytes.count {
            let id = String(bytes: bytes[offset ..< offset + 4], encoding: .ascii) ?? ""
            let size = u32(offset + 4)
            let body = offset + 8
            if id == "fmt " {
                let format = u16(body)
                let isMono16k = u16(body + 2) == 1 && u32(body + 4) == 16000
                if isMono16k && format == 1 && u16(body + 14) == 16 {
                    bitsPerSample = 16
                } else if isMono16k && format == 3 && u16(body + 14) == 32 {
                    bitsPerSample = 32
                }
            } else if id == "data" {
                let length = min(size, bytes.count - body)
                if bitsPerSample == 16 {
                    let count = length / 2
                    var samples = [Float](repeating: 0.0, count: count)
                    for i in 0 ..< count {
                        let value = Int16(bitPattern: UInt16(bytes[body + 2 * i]) | UInt16(bytes[body + 2 * i + 1]) << 8)
                        samples[i] = Float(value) / 32768.0
                    }
                    return samples
                } else if bitsPerSample == 32 {
                    let count = length / 4
                    var samples = [Float](repeating: 0.0, count: count)
                    for i in 0 ..< count {
                        samples[i] = Float(bitPattern: UInt32(u32(body + 4 * i)))
                    }
                    return samples
                }
                XCTFail("not 16 kHz mono PCM16 or Float32")
                return []
            }
            offset = body + size + (size & 1)
        }
        XCTFail("no data chunk")
        return []
    }

    // MARK: - Generated audio

    /// Uniform white noise in -1...1, the same for the same seed.
    static func whiteNoise(count: Int, seed: UInt32 = 7) -> [Float] {
        var state = seed
        return (0 ..< count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return Float(state >> 8) / 16777216.0 * 2.0 - 1.0
        }
    }

    /// Pink noise: Paul Kellet's refined filter over `whiteNoise`.
    static func pinkNoise(count: Int, seed: UInt32 = 11) -> [Float] {
        var b0: Float = 0.0, b1: Float = 0.0, b2: Float = 0.0, b3: Float = 0.0, b4: Float = 0.0, b5: Float = 0.0, b6: Float = 0.0
        return TestResources.whiteNoise(count: count, seed: seed).map { w in
            b0 = 0.99886 * b0 + w * 0.0555179
            b1 = 0.99332 * b1 + w * 0.0750759
            b2 = 0.96900 * b2 + w * 0.1538520
            b3 = 0.86650 * b3 + w * 0.3104856
            b4 = 0.55000 * b4 + w * 0.5329522
            b5 = -0.7616 * b5 - w * 0.0168980
            let value = b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362
            b6 = w * 0.115926
            return value
        }
    }

    /// Mains hum: 50 Hz and its harmonics 2-5, each at 1/k.
    static func hum(count: Int) -> [Float] {
        return (0 ..< count).map { index in
            let time = Float(index) / 16000.0
            var value: Float = 0.0
            for k in 1 ... 5 {
                value += sin(2.0 * Float.pi * 50.0 * Float(k) * time) / Float(k)
            }
            return value
        }
    }

    /// RMS level in dBFS.
    static func rmsDecibels(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else {
            return -160.0
        }
        let power = samples.reduce(Float(0.0)) { $0 + $1 * $1 } / Float(samples.count)
        return power > 0.0 ? 10.0 * log10(power) : -160.0
    }

    /// `samples` scaled to an RMS level of `decibels` dBFS.
    static func scaled(_ samples: [Float], toDecibels decibels: Float) -> [Float] {
        let gain = pow(10.0, (decibels - TestResources.rmsDecibels(samples)) / 20.0)
        return samples.map { $0 * gain }
    }
}
