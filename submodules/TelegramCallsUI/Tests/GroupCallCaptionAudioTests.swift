import XCTest
@testable import TelegramCallsUI

private final class FakeCaptionAudioContext: GroupCallCaptionAudioContext {
    var enabled: [Bool] = []
    var audio: [UInt32: [Float]] = [:]
    var statistics: String?

    func setCaptionAudioEnabled(_ enabled: Bool) {
        self.enabled.append(enabled)
    }

    func takeCaptionAudio() -> [UInt32: [Float]] {
        let audio = self.audio
        self.audio = [:]
        return audio
    }

    func captionAudioStatistics() -> String? {
        return self.statistics
    }
}

final class GroupCallCaptionAudioTests: XCTestCase {
    /// Captions turned on while the call is still joining: the tap goes on when the engine is made, and the drain
    /// that was handed out before reads it.
    func testCaptionsTurnedOnBeforeTheEngineReadItOnceItIsThere() {
        let captionAudio = GroupCallCaptionAudio()
        captionAudio.setEnabled(true)
        let drain = captionAudio.drain
        XCTAssertEqual(drain(), [:])
        let context = FakeCaptionAudioContext()
        context.audio = [0: [0.5], 7: [0.25]]
        context.statistics = "rings claimed 2"
        captionAudio.attach(context)
        XCTAssertEqual(context.enabled, [true])
        XCTAssertEqual(drain(), [0: [0.5], 7: [0.25]])
        XCTAssertEqual(captionAudio.statistics(), "rings claimed 2")
        captionAudio.setEnabled(false)
        XCTAssertEqual(context.enabled, [true, false])
    }

    func testAnEngineMadeWithCaptionsOffIsLeftOff() {
        let captionAudio = GroupCallCaptionAudio()
        let context = FakeCaptionAudioContext()
        captionAudio.attach(context)
        XCTAssertEqual(context.enabled, [])
        captionAudio.setEnabled(true)
        XCTAssertEqual(context.enabled, [true])
    }

    /// A screen share's audio is nobody's speech: it never reaches the captions (it would take one of their 4 sessions).
    func testAScreenSharesAudioIsDropped() {
        let captionAudio = GroupCallCaptionAudio()
        let context = FakeCaptionAudioContext()
        captionAudio.attach(context)
        captionAudio.setEnabled(true)
        captionAudio.setIgnoredKeys([9])
        captionAudio.ignoreKey(11)
        context.audio = [0: [0.5], 5: [0.25], 9: [0.75], 11: [0.125]]
        XCTAssertEqual(captionAudio.drain(), [0: [0.5], 5: [0.25]])
        captionAudio.setIgnoredKeys([])
        context.audio = [9: [0.75]]
        XCTAssertEqual(captionAudio.drain(), [9: [0.75]])
    }
}
