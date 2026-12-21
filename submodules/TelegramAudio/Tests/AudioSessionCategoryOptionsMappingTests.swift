import XCTest
import AVFoundation
@testable import TelegramAudio

/// The policy's category options as `AVAudioSession` gets them (`nativeAudioSessionCategoryOptions`). An option the
/// mapping drops fails silently: the session is configured without it.
final class AudioSessionCategoryOptionsMappingTests: XCTestCase {
    func testEveryPolicyOptionReachesTheSession() {
        #if canImport(AlarmKit) //Xcode 26
        let bluetoothHFP: AVAudioSession.CategoryOptions = .allowBluetoothHFP
        #else
        let bluetoothHFP: AVAudioSession.CategoryOptions = .allowBluetooth
        #endif
        XCTAssertEqual(nativeAudioSessionCategoryOptions([]), [])
        XCTAssertEqual(nativeAudioSessionCategoryOptions(.mixWithOthers), .mixWithOthers)
        XCTAssertEqual(nativeAudioSessionCategoryOptions(.allowBluetoothHFP), bluetoothHFP)
        XCTAssertEqual(nativeAudioSessionCategoryOptions(.allowBluetoothA2DP), .allowBluetoothA2DP)
        // With Debug Settings ▸ "Recording: respect system microphone" a recording reaches the speaker only through
        // this option, the speaker port override being skipped (#307).
        XCTAssertEqual(nativeAudioSessionCategoryOptions(.defaultToSpeaker), .defaultToSpeaker)
        XCTAssertEqual(
            nativeAudioSessionCategoryOptions([.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]),
            [.allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        )
    }
}
