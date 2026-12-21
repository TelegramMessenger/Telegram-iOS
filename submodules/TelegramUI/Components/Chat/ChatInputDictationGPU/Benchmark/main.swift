import Foundation
import Metal
import ChatInputDictationEngine
import ChatInputDictationGPU
import OpusBinding

// A voice message's on-device transcription as the app runs it (`MessageTranscriber` on a `DictationModelStore` with
// the GPU's encoder and tinylid classifier, `loadAhead` at the "tap", the audio from Ogg Opus decoded at 16 kHz), timed
// stage by stage, for a Mac with a phone's chip (the MacBook Neo's A18 Pro) reached over SSH. Measuring only.
//
// usage: SpeechBenchmark <models folder: tinylid.bin, silero_vad.onnx, en-ru-uk.tzf> <TinyASRGPU.metallib>
//                        <audio: 16 kHz mono .wav, or raw float32 .f32> [warm rounds, 5]
// TINYASR_PROFILE=1 TINYASR_TIMELINE=1 in the environment: tinyasr's stage profile after each pass (patch 0004).
// BENCH_COLD_ONLY=1: one cold round, then exit, so a script times the first transcription of fresh processes.

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    print("usage: SpeechBenchmark <models folder> <TinyASRGPU.metallib> <audio.wav|.f32> [warm rounds]")
    exit(2)
}
let models = URL(fileURLWithPath: arguments[1])
let libraryURL = URL(fileURLWithPath: arguments[2])
let audioURL = URL(fileURLWithPath: arguments[3])
let warmRounds = arguments.count > 4 ? Int(arguments[4]) ?? 5 : 5

let profiling = ProcessInfo.processInfo.environment["TINYASR_PROFILE"] != nil
let coldOnly = ProcessInfo.processInfo.environment["BENCH_COLD_ONLY"] != nil
let processStart = CFAbsoluteTimeGetCurrent()

/// The current round's tap: the store's and the GPU's lines are stamped from it.
final class TapClock: @unchecked Sendable {
    private let lock = NSLock()
    private var tap = CFAbsoluteTimeGetCurrent()

    func reset() {
        self.lock.lock()
        self.tap = CFAbsoluteTimeGetCurrent()
        self.lock.unlock()
    }

    func stamp() -> String {
        self.lock.lock()
        defer { self.lock.unlock() }
        return String(format: "%8.1f ms", (CFAbsoluteTimeGetCurrent() - self.tap) * 1000)
    }
}
let tapClock = TapClock()

func now() -> CFAbsoluteTime {
    return CFAbsoluteTimeGetCurrent()
}

func ms(_ seconds: Double) -> String {
    return String(format: "%.1f", seconds * 1000.0)
}

func median(_ values: [Double]) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[sorted.count / 2]
}

var failures: [String] = []

/// The process's physical footprint (what iOS's memory limit counts), now and its peak.
func footprint() -> (now: UInt64, peak: UInt64) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else {
        return (0, 0)
    }
    return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)))
}

func run() {
    // The device, explicitly (a command-line tool may get none from the default call)
    guard let device = MTLCreateSystemDefaultDevice() ?? MTLCopyAllDevices().first else {
        print("no Metal device")
        exit(1)
    }
    print("device: \(device.name), Metal 4 GPU path: \(TinyASRGPUSupport.isSupported(device: device))")
    print("host: \(ProcessInfo.processInfo.processorCount) cores, threads for tinyasr: \(DictationDeviceCapability.tinyASRThreads), beam \(DictationDeviceCapability.beamWidth), thermal \(ProcessInfo.processInfo.thermalState.rawValue), profile \(profiling)")

    // A voice note written before (`.ogg`, BENCH_WRITE_OGG) is read from the disk at each tap, as the app reads the
    // message's file; any other audio is encoded into one first.
    let readsAtTap = audioURL.pathExtension == "ogg"
    let voiceNote = readsAtTap ? try! Data(contentsOf: audioURL) : encodeVoiceNote()
    if let path = ProcessInfo.processInfo.environment["BENCH_WRITE_OGG"] {
        try! voiceNote.write(to: URL(fileURLWithPath: path))
        print("wrote \(voiceNote.count) bytes to \(path)")
        exit(0)
    }
    var decodeTimes: [Double] = []
    var decoded: [Float] = []
    for _ in 0 ..< (coldOnly ? 0 : 5) {
        let start = now()
        let pcm = OggOpusDecoder.decodeMonoFloat(from: voiceNote, sampleRate: 16000)!
        decodeTimes.append(now() - start)
        decoded = pcm.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
    if !coldOnly {
        print("opus: \(voiceNote.count / 1024) KB voice note, decoded at 16 kHz in \(ms(median(decodeTimes))) ms (median of 5), \(decoded.count) samples")
    }
    runRounds(device: device, voiceNote: voiceNote, readsAtTap: readsAtTap, decoded: decoded)
}

/// The audio as the app gets it: an Ogg Opus voice note, encoded as the app records one (48 kHz mono 16-bit,
/// TGOggOpusWriter); the app decodes it straight at 16 kHz.
func encodeVoiceNote() -> Data {
    let source: [Float]
    if audioURL.pathExtension == "f32" {
        let data = try! Data(contentsOf: audioURL)
        source = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    } else {
        source = MessageAudioDecoder.decode(url: audioURL) ?? []
    }
    guard !source.isEmpty else {
        print("no audio in \(audioURL.path)")
        exit(1)
    }
    print("audio: \(audioURL.lastPathComponent), \(String(format: "%.1f", Double(source.count) / 16000.0)) s")
    let item = TGDataItem(data: Data())!
    let writer = TGOggOpusWriter()
    _ = writer.begin(with: item)
    var upsampled = [Int16](repeating: 0, count: 960)
    var position = 0
    while position < source.count {
        let count = min(320, source.count - position)
        for i in 0 ..< count * 3 {
            // linear interpolation 16 -> 48 kHz
            let x = Double(position) + Double(i) / 3.0
            let a = Int(x)
            let b = min(a + 1, source.count - 1)
            let f = Float(x - Double(a))
            let value = source[a] * (1 - f) + source[b] * f
            upsampled[i] = Int16(max(-32768, min(32767, (value * 32767).rounded())))
        }
        _ = upsampled.withUnsafeBytes { bytes in
            writer.writeFrame(UnsafeMutablePointer(mutating: bytes.bindMemory(to: UInt8.self).baseAddress!), frameByteCount: UInt(count * 3 * 2))
        }
        position += count
    }
    _ = writer.writeFrame(nil, frameByteCount: 0)
    return item.data()!
}

func runRounds(device: MTLDevice, voiceNote: Data, readsAtTap: Bool, decoded: [Float]) {
    // The store and the GPU's makers, as ChatInputDictationModels sets them
    let pack = TinyASRPack(name: "en-ru-uk", languages: ["en", "ru", "uk"])
    let store = DictationModelStore(locations: DictationModelStore.Locations(languageIdentifier: models.appendingPathComponent("tinylid.bin"), voiceActivity: models.appendingPathComponent("silero_vad.onnx"), packs: [pack: models.appendingPathComponent("en-ru-uk.tzf")]), log: { line in
        print("   \(tapClock.stamp())  [store] \(line)")
    })
    final class Made: @unchecked Sendable {
        var encoder: TinyASRGPUEncoder?
        var classifier: TinyLIDGPUClassifier?
    }
    let made = Made()
    store.hostEncoderMaker = { url in
        let encoder = TinyASRGPUEncoder.make(packURL: url, libraryURL: libraryURL, device: device, log: { print("   \(tapClock.stamp())  [gpu] \($0)") })
        encoder?.waitBound = 60
        // BENCH_EXPAND: the weights expanded once a pass (off in the app: memory against time)
        if ProcessInfo.processInfo.environment["BENCH_EXPAND"] != nil {
            encoder?.expandsWeights = true
        }
        made.encoder = encoder
        return encoder
    }
    store.languageClassifierMaker = { url in
        let classifier = TinyLIDGPUClassifier.make(fileURL: url, libraryURL: libraryURL, device: device, log: { print("   \(tapClock.stamp())  [gpu] \($0)") })
        classifier?.waitBound = 60
        made.classifier = classifier
        return classifier
    }

    var configuration = MessageTranscriber.Configuration()
    configuration.encoder = .host
    configuration.languageClassifier = .host
    configuration.logsTinyASRProfile = profiling
    let routing = MessageTranscriber.routing(packs: [pack], downloaded: [pack])

    struct Round {
        var audio = 0.0
        var firstText = 0.0
        var done = 0.0
        var tinylid = ""
        var words = 0
        var hash = ""
    }
    func round(_ label: String) -> Round {
        let callbacks = DispatchQueue(label: "bench.callbacks")
        var result = Round()
        var lines: [String] = []
        let tap = now()
        tapClock.reset()
        let transcriber = MessageTranscriber(store: store, routing: { routing }, prepare: { _, _ in true }, configuration: configuration, log: { line in
            let stamped = "\(String(format: "%8.1f", (now() - tap) * 1000)) ms  \(line)"
            callbacks.async {
                lines.append(stamped)
            }
            if line.hasPrefix("tinylid: ") {
                callbacks.async {
                    result.tinylid = line
                }
            }
        })
        if ProcessInfo.processInfo.environment["BENCH_NO_LOADAHEAD"] == nil {
            transcriber.loadAhead()
        }
        let note = readsAtTap ? try! Data(contentsOf: audioURL) : voiceNote
        let pcm = OggOpusDecoder.decodeMonoFloat(from: note, sampleRate: 16000)!
        let samples: [Float] = pcm.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        result.audio = now() - tap
        let finished = DispatchSemaphore(value: 0)
        var first: CFAbsoluteTime?
        transcriber.transcribe(samples, callbackQueue: callbacks, downloadProgress: { _ in }, update: { _ in
            if first == nil {
                first = now()
            }
        }, completion: { outcome in
            result.done = now() - tap
            result.firstText = (first ?? now()) - tap
            if case let .transcribed(_, text, _) = outcome {
                result.words = text.split(separator: " ").count
                // FNV-1a of the text: the same words, not only as many
                var hash: UInt32 = 2166136261
                for byte in text.utf8 {
                    hash = (hash ^ UInt32(byte)) &* 16777619
                }
                result.hash = String(format: "%08x", hash)
            } else {
                failures.append("\(label): \(outcome)")
            }
            finished.signal()
        })
        finished.wait()
        callbacks.sync {}
        print("— \(label): audio \(ms(result.audio)) ms, first text \(ms(result.firstText)) ms, whole text \(ms(result.done)) ms, \(result.words) words, thermal \(ProcessInfo.processInfo.thermalState.rawValue)")
        for line in lines {
            print("   \(line)")
        }
        if !result.tinylid.hasSuffix(", gpu") {
            failures.append("\(label): tinylid not on the GPU (\(result.tinylid))")
        }
        return result
    }

    var rounds: [Round] = []
    if coldOnly {
        // idle before the tap, as an app is before a person taps Transcribe (the CPU clocks down)
        let idle = Double(ProcessInfo.processInfo.environment["BENCH_IDLE"] ?? "") ?? 3.0
        Thread.sleep(forTimeInterval: idle)
        print("process start → tap: \(ms(now() - processStart)) ms (\(idle) s idle)")
        let cold = round("cold (a fresh process: nothing loaded, GPU builds)")
        print("COLD audio \(ms(cold.audio)) first \(ms(cold.firstText)) whole \(ms(cold.done)) words \(cold.words) text \(cold.hash)")
        print(String(format: "footprint: peak %.1f MB, now %.1f MB", Double(footprint().peak) / 1048576, Double(footprint().now) / 1048576))
        exit(failures.isEmpty ? 0 : 1)
    }
    rounds.append(round("cold (nothing loaded, GPU builds)"))
    for i in 1 ... warmRounds {
        Thread.sleep(forTimeInterval: 2.0)
        rounds.append(round("warm \(i)"))
    }
    Thread.sleep(forTimeInterval: 2.0)
    store.releaseLoadedModels()
    Thread.sleep(forTimeInterval: 0.5)
    rounds.append(round("cold again (models released, as after 60 s idle)"))
    if let counters = made.encoder?.counters, counters.fallbacks > 0 {
        failures.append("the GPU encoder left \(counters.fallbacks) calls to the CPU")
    }

    let warm = Array(rounds[1 ... warmRounds])
    print("\nwarm median of \(warmRounds): audio \(ms(median(warm.map(\.audio)))) ms, first text \(ms(median(warm.map(\.firstText)))) ms, whole text \(ms(median(warm.map(\.done)))) ms")

    // Calibration against the Duo (tinylid on 30 s of speech: 401 ms on its CPU, 33 ms on its GPU)
    let ranges = SpeechTrim.keptRanges(of: Array(decoded.prefix(90 * 16000)), limitSamples: 30 * 16000)
    var window: [Float] = []
    for range in ranges {
        window += decoded[range]
    }
    let lidGroup = DispatchSemaphore(value: 0)
    var lid: TinyLIDModel?
    store.languageIdentifier { model in
        lid = model
        lidGroup.signal()
    }
    lidGroup.wait()
    if let lid, let classifier = made.classifier {
        var cpu: [Double] = []
        var gpu: [Double] = []
        for _ in 0 ..< 5 {
            var start = now()
            _ = lid.predict(window, exact: false)
            cpu.append(now() - start)
            start = now()
            let prediction = lid.predict(window, exact: false, host: classifier, accept: { _ in true })
            gpu.append(now() - start)
            if prediction.classifiedBy != "gpu" {
                failures.append("calibration: \(prediction.classifiedBy)")
            }
        }
        print("tinylid on \(String(format: "%.1f", Double(window.count) / 16000.0)) s of speech: CPU \(ms(median(cpu))) ms, GPU \(ms(median(gpu))) ms (median of 5; the Duo: 401 / 33 ms)")
    }

    if failures.isEmpty {
        print("\nOK: every run on the GPU")
        exit(0)
    }
    print("\nFAILED:\n" + failures.joined(separator: "\n"))
    exit(1)
}

// As the app's transcription queue: user-initiated, so the performance cores
DispatchQueue(label: "bench", qos: .userInitiated).async {
    run()
}
dispatchMain()
