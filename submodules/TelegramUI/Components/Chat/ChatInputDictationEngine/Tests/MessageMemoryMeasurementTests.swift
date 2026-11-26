import Foundation
import XCTest
import Darwin
@testable import ChatInputDictationEngine

/// What a long voice message costs in memory on the device's path (the guide of 2026-11-24, §8.3: Android allows 300 MB
/// of samples, about 82 minutes; the alignment's phase 4 measures before raising our limit,
/// `LocalMessageTranscriptionGate.maximumDuration`). Not a check: it runs only when asked, one length a run (the
/// allocator keeps what an earlier length took), and prints the numbers:
///
///     ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests \
///         --test_filter=MessageMemoryMeasurementTests --test_env=TINYASR_MEASURE_MINUTES=10 --test_output=all
///
/// The message is `ru-long.wav` (9 s) repeated with half a second of silence, in Russian on en-ru-uk with the device's
/// beam, as `MessageTranscriber` runs it. Measured: the process's physical footprint (what jetsam counts on a phone)
/// before the samples exist and at its highest while tinyasr runs, sampled every 10 ms.
final class MessageMemoryMeasurementTests: XCTestCase {
    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { raw in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), raw, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private final class Peak: @unchecked Sendable {
        let lock = NSLock()
        var value: UInt64 = 0
        var running = true
    }

    func testPeakMemoryOfALongMessage() throws {
        guard let minutesText = ProcessInfo.processInfo.environment["TINYASR_MEASURE_MINUTES"], let minutes = Double(minutesText) else {
            throw XCTSkip("set TINYASR_MEASURE_MINUTES to measure")
        }
        let asr = try Data(contentsOf: TestResources.modelURL("en-ru-uk.tzf"))
        let vad = try Data(contentsOf: TestResources.voiceActivityModelURL)
        let models = try TinyASRModels(asr: asr, vad: vad, threads: DictationDeviceCapability.tinyASRThreads)
        let clip = TestResources.clip("ru-long.wav") + [Float](repeating: 0.0, count: 8000)
        let modelsLoaded = MessageMemoryMeasurementTests.footprint()

        let target = Int(minutes * 60.0 * 16000.0)
        var samples: [Float] = []
        samples.reserveCapacity(target)
        while samples.count < target {
            samples.append(contentsOf: clip.prefix(target - samples.count))
        }
        let withSamples = MessageMemoryMeasurementTests.footprint()

        let peak = Peak()
        peak.value = withSamples
        let sampler = Thread {
            while true {
                let value = MessageMemoryMeasurementTests.footprint()
                peak.lock.lock()
                peak.value = max(peak.value, value)
                let running = peak.running
                peak.lock.unlock()
                if !running {
                    break
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        sampler.start()
        let start = CFAbsoluteTimeGetCurrent()
        var words = 0
        do {
            let file = try XCTUnwrap(TinyASRFile(models: models, samples: samples, languages: ["ru"], beam: DictationDeviceCapability.beamWidth))
            while let piece = file.next() {
                words += piece.count
            }
        }
        let seconds = CFAbsoluteTimeGetCurrent() - start
        peak.lock.lock()
        peak.running = false
        let highest = peak.value
        peak.lock.unlock()
        let afterwards = MessageMemoryMeasurementTests.footprint()

        let megabyte = 1024.0 * 1024.0
        let samplesSize = Double(samples.count * MemoryLayout<Float>.size) / megabyte
        print(String(format: "MEASURE minutes %.0f: samples %.1f MB; footprint models %.1f MB, with samples %.1f MB, peak %.1f MB (+%.1f MB over the models), after %.1f MB; %d words in %.1f s",
            minutes, samplesSize, Double(modelsLoaded) / megabyte, Double(withSamples) / megabyte, Double(highest) / megabyte, Double(highest - min(highest, modelsLoaded)) / megabyte, Double(afterwards) / megabyte, words, seconds))
        XCTAssertGreaterThan(words, 0)
        withExtendedLifetime(samples) {
        }
    }
}
