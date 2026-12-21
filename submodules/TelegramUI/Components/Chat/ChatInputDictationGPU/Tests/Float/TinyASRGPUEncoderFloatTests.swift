import Foundation
import XCTest
import ChatInputDictationEngine
import ChatInputDictationGPU

/// The GPU's encoder frames against tinyasr's own encoder on its float kernel (this target runs with
/// `TINYASR_KERNEL=f32`, which tinyasr reads once a process): both compute the float model, so they agree to fp16's
/// precision. Against tinyasr's int8 activations (the app's CPU path) a call's frames drift further on speech the
/// pack doesn't write (0.979 at the end of a 26 s call of the Uzbek pack on Russian speech, 2026-12-02), which is
/// the int8 path's, not the GPU's.
final class TinyASRGPUEncoderFloatTests: XCTestCase {
    /// Every call a file pass makes (its pieces and its end-of-turn checks), for every pack, on both talks and a
    /// 2.6 s cut: as many frames as tinyasr's, each at a cosine of at least 0.9999.
    func testEveryCallMatchesTinyASRsOwnEncoder() throws {
        XCTAssertEqual(ProcessInfo.processInfo.environment["TINYASR_KERNEL"], "f32", "tinyasr's float kernel")
        let enTalk = TestResources.clip("en-talk.wav")
        let audios: [(String, [Float])] = [("en-talk", enTalk), ("ru-talk", TestResources.clip("ru-talk.wav")), ("2.6 s", Array(enTalk.prefix(41600)))]
        for pack in GPUTestSupport.packs {
            let models = try GPUTestSupport.models(pack)
            let encoder = try GPUTestSupport.encoder(pack)
            let language = try XCTUnwrap(GPUTestSupport.packLanguage[pack])
            for (label, samples) in audios {
                let recorder = RecordingEncoder(encoder, keepsData: true)
                _ = try GPUTestSupport.words(models, samples, language, encoder: recorder)
                let calls = recorder.calls
                XCTAssertFalse(calls.isEmpty, "\(pack) \(label)")
                var worst: Float = 1
                for (i, call) in calls.enumerated() {
                    XCTAssertGreaterThan(call.te, 0, "\(pack) \(label) call \(i): the GPU declined")
                    guard call.te > 0 else {
                        continue
                    }
                    let own = models.encodeOwn(features: call.features, frames: call.frames, language: call.language)
                    XCTAssertEqual(own.count, call.te * call.width, "\(pack) \(label) call \(i): frames")
                    guard own.count == call.output.count else {
                        continue
                    }
                    for f in 0 ..< call.te {
                        let range = f * call.width ..< (f + 1) * call.width
                        worst = min(worst, GPUTestSupport.cosine(own[range], call.output[range]))
                    }
                }
                XCTAssertGreaterThanOrEqual(worst, 0.9999, "\(pack) \(label): the worst frame's cosine")
                print("[gpu] \(pack) \(label): \(calls.count) calls, worst frame cosine \(worst)")
            }
        }
    }
}
