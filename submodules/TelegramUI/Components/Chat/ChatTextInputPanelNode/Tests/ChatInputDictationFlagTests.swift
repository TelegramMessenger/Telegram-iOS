import Foundation
import XCTest
import TelegramUIPreferences
@testable import ChatTextInputPanelNode

/// Voice dictation in the composer (a locked voice recording written out live, then Edit / Enhance) is Settings ▸ Data
/// and Storage ▸ Transcription ▸ "Transcribe While Recording" (the user, 2026-11-24; it replaced Debug Settings ▸ "Chat:
/// voice dictation"), on by default.
final class ChatInputDictationFlagTests: XCTestCase {
    func testDictationIsOnByDefault() {
        XCTAssertTrue(ChatTextInputPanelDictation.isEnabled(speechSettings: .defaultSettings))
    }

    func testTheLiveTextSwitchTurnsItOff() {
        var settings = SpeechRecognitionSettings.defaultSettings
        settings.liveText = false
        XCTAssertFalse(ChatTextInputPanelDictation.isEnabled(speechSettings: settings))
    }

    /// Turned off, it stays off across a save and a load.
    func testTurningItOffIsKept() throws {
        var settings = SpeechRecognitionSettings.defaultSettings
        settings.liveText = false
        let decoded = try JSONDecoder().decode(SpeechRecognitionSettings.self, from: try JSONEncoder().encode(settings))
        XCTAssertFalse(ChatTextInputPanelDictation.isEnabled(speechSettings: decoded))
    }
}
