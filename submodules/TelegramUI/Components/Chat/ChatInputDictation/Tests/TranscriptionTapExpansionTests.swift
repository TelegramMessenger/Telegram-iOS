import XCTest
@testable import ChatInputDictation

final class TranscriptionTapExpansionTests: XCTestCase {
    /// A tap that starts a transcription over stored text (a remake, Debug Settings ▸ "Speech: Re-transcribe Every
    /// Time", a stored error, a pending text left from another launch): the start sets `inProgress`, and its layout,
    /// which runs at once, opens it on the stored text. The tap opened it; it must not close it again.
    func testATapThatStartedATranscriptionOverStoredTextLeavesItOpen() {
        XCTAssertEqual(TranscriptionTapExpansion.step(atTap: .collapsed, now: .expanded), .none)
    }

    /// The start set `inProgress` and nothing laid it out yet, or there is no text to show: it opens as it comes.
    func testATapThatStartedATranscriptionLeavesItInProgress() {
        XCTAssertEqual(TranscriptionTapExpansion.step(atTap: .collapsed, now: .inProgress), .none)
    }

    /// Stored text and nothing started (or a transcription of it already running): the tap opens it.
    func testATapOnACollapsedTranscriptionOpensIt() {
        XCTAssertEqual(TranscriptionTapExpansion.step(atTap: .collapsed, now: .collapsed), .open)
    }

    func testATapOnAnOpenTranscriptionClosesIt() {
        XCTAssertEqual(TranscriptionTapExpansion.step(atTap: .expanded, now: .expanded), .collapse)
    }

    func testATapOnALockedTranscriptionDoesNothing() {
        XCTAssertEqual(TranscriptionTapExpansion.step(atTap: .locked, now: .locked), .none)
    }
}
