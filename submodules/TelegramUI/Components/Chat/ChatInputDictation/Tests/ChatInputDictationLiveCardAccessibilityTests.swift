import XCTest
@testable import ChatInputDictation

/// Which elements VoiceOver finds on the live card for its state (the card posts a layout change when this set, or
/// whether it has text, changes).
final class ChatInputDictationLiveCardAccessibilityTests: XCTestCase {
    private typealias Item = ChatInputDictationLiveCard.AccessibilityItem

    private func items(isDismissing: Bool = false, isEnhanceVisible: Bool = false, isRecordMoreSettled: Bool = false, isTextEmpty: Bool = false, hasPlaceholder: Bool = false, isTextSendShown: Bool = false) -> [Item] {
        return ChatInputDictationLiveCard.accessibilityItems(isDismissing: isDismissing, isEnhanceVisible: isEnhanceVisible, isRecordMoreSettled: isRecordMoreSettled, isTextEmpty: isTextEmpty, hasPlaceholder: hasPlaceholder, isTextSendShown: isTextSendShown)
    }

    func testListeningBeforeTheFirstWordReadsThePlaceholderAlone() {
        XCTAssertEqual(self.items(isTextEmpty: true, hasPlaceholder: true, isTextSendShown: true), [.text])
        // Paused with nothing written and nothing to say: nothing at all.
        XCTAssertEqual(self.items(isTextEmpty: true, hasPlaceholder: false), [])
    }

    func testWordsWhileRecordingComeWithTheSendButton() {
        XCTAssertEqual(self.items(isTextEmpty: false), [.text])
        XCTAssertEqual(self.items(isTextEmpty: false, isTextSendShown: true), [.text, .send])
    }

    func testOverAVoiceDraftTopToBottom() {
        XCTAssertEqual(self.items(isEnhanceVisible: true, isRecordMoreSettled: true, isTextEmpty: false, isTextSendShown: true), [.enhance, .recordMore, .text, .send])
        // Enhance needs text to work on; record more does not.
        XCTAssertEqual(self.items(isEnhanceVisible: true, isRecordMoreSettled: true, isTextEmpty: true, hasPlaceholder: false, isTextSendShown: true), [.recordMore])
    }

    func testNothingWhileItGoes() {
        XCTAssertEqual(self.items(isDismissing: true, isEnhanceVisible: true, isRecordMoreSettled: true, isTextEmpty: false, isTextSendShown: true), [])
    }
}
