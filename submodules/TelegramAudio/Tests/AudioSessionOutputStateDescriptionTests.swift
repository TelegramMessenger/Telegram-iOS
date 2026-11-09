import XCTest
import AVFoundation
import TelegramAudio

/// The output side of the audio session as the app log reports it on every route change, activation and, during a call,
/// hardware volume change (bug #205: voices too loud in a group call on wired headphones at the lowest hardware volume;
/// the log must show whether the call left voiceChat, which output it played to and what the hardware volume was).
final class AudioSessionOutputStateDescriptionTests: XCTestCase {
    private let wiredHeadphones = AudioSessionRoutePort(portType: .headphones, uid: "Wired Headphones", name: "Headphones")
    private let speaker = AudioSessionRoutePort(portType: .builtInSpeaker, uid: "Speaker", name: "Speaker")

    func testAVoiceChatOnWiredHeadphones() {
        let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .allowBluetoothHFP, .allowBluetoothA2DP]
        XCTAssertEqual(
            audioSessionOutputStateDescription(category: .playAndRecord, mode: .voiceChat, options: options, outputs: [self.wiredHeadphones], outputVolume: 0.0625),
            "category=AVAudioSessionCategoryPlayAndRecord mode=AVAudioSessionModeVoiceChat options=37 route.outputs=[Headphones [Headphones]] outputVolume=0.062"
        )
    }

    func testSeveralOutputsAndNone() {
        XCTAssertEqual(
            audioSessionOutputStateDescription(category: .playback, mode: .default, options: [], outputs: [self.wiredHeadphones, self.speaker], outputVolume: 1.0),
            "category=AVAudioSessionCategoryPlayback mode=AVAudioSessionModeDefault options=0 route.outputs=[Headphones [Headphones], Speaker [Speaker]] outputVolume=1.000"
        )
        XCTAssertEqual(
            audioSessionOutputStateDescription(category: .playAndRecord, mode: .voiceChat, options: [], outputs: [], outputVolume: 0.0),
            "category=AVAudioSessionCategoryPlayAndRecord mode=AVAudioSessionModeVoiceChat options=0 route.outputs=[] outputVolume=0.000"
        )
    }

    func testRouteChangeReasons() {
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(.newDeviceAvailable), "newDeviceAvailable")
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(.oldDeviceUnavailable), "oldDeviceUnavailable")
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(.categoryChange), "categoryChange")
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(.override), "override")
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(.routeConfigurationChange), "routeConfigurationChange")
        XCTAssertEqual(audioSessionRouteChangeReasonDescription(AVAudioSession.RouteChangeReason(rawValue: 99)!), "99")
    }
}
