import XCTest
@testable import ChatInputDictation

/// An update of the chat's history that brings a voice or video message's stored transcription: the bubble keeps its
/// top, as a tap on Transcribe does, only while the transcription is open and the text it shows changes.
final class TranscriptionResizeTests: XCTestCase {
    /// The first text of a transcription the tap started: it opens the bubble.
    func testTheFirstTextOfAnOpeningTranscriptionKeepsTheTop() {
        XCTAssertTrue(TranscriptionResize.keepsTop(state: .inProgress, shown: nil, next: "Hello"))
    }

    /// A partial text growing, and the final text replacing the last partial.
    func testAnOpenTranscriptionsChangingTextKeepsTheTop() {
        XCTAssertTrue(TranscriptionResize.keepsTop(state: .expanded, shown: "Hello", next: "Hello there"))
        XCTAssertTrue(TranscriptionResize.keepsTop(state: .expanded, shown: "Hello there", next: "Hello, there."))
    }

    /// A reaction, a read mark, an edit of the caption: the transcription is not what changes.
    func testAnUpdateThatLeavesTheTextAloneKeepsTheListsPlacement() {
        XCTAssertFalse(TranscriptionResize.keepsTop(state: .expanded, shown: "Hello", next: "Hello"))
        XCTAssertFalse(TranscriptionResize.keepsTop(state: .inProgress, shown: nil as String?, next: nil))
    }

    /// A text stored while the bubble doesn't show it (another device's, a transcription the reader closed): it doesn't
    /// change the bubble's height.
    func testAClosedTranscriptionKeepsTheListsPlacement() {
        XCTAssertFalse(TranscriptionResize.keepsTop(state: .collapsed, shown: nil, next: "Hello"))
        XCTAssertFalse(TranscriptionResize.keepsTop(state: .locked, shown: nil, next: "Hello"))
    }
}
