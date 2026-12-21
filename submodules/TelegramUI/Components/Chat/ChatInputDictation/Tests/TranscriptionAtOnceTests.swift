import XCTest
@testable import ChatInputDictation

final class TranscriptionAtOnceTests: XCTestCase {
    private func decide(
        stored: TranscriptionAtOnce.Stored,
        state: TranscriptionTapExpansion.State = .collapsed,
        offersTranscribe: Bool = true,
        isRoundVideo: Bool = false,
        retranscribesEveryTime: Bool = false,
        showsWholeText: Bool = false,
        isFolded: Bool = false
    ) -> TranscriptionAtOnce.Decision {
        return TranscriptionAtOnce.decide(stored: stored, state: state, offersTranscribe: offersTranscribe, isRoundVideo: isRoundVideo, retranscribesEveryTime: retranscribesEveryTime, showsWholeText: showsWholeText, isFolded: isFolded)
    }

    private let asBefore = TranscriptionAtOnce.Decision(showsTextAtOnce: false, isPreview: false, foldsInSteps: false)

    /// A voice message whose finished transcription is stored: its preview at once.
    func testFinishedTextShowsItsPreviewAtOnce() {
        XCTAssertEqual(decide(stored: .finished), TranscriptionAtOnce.Decision(showsTextAtOnce: true, isPreview: true, foldsInSteps: true))
        XCTAssertEqual(decide(stored: .finished, state: .expanded), TranscriptionAtOnce.Decision(showsTextAtOnce: false, isPreview: true, foldsInSteps: true))
    }

    /// The preview tapped, or a Transcribe tap asked for the text: the whole text.
    func testWholeText() {
        XCTAssertEqual(decide(stored: .finished, showsWholeText: true), TranscriptionAtOnce.Decision(showsTextAtOnce: true, isPreview: false, foldsInSteps: true))
        XCTAssertEqual(decide(stored: .finished, state: .expanded, showsWholeText: true), TranscriptionAtOnce.Decision(showsTextAtOnce: false, isPreview: false, foldsInSteps: true))
    }

    /// Folded away by the chevron: a plain voice message, whatever was open before, until →A opens it.
    func testAFoldedTextDoesntShowAtOnce() {
        XCTAssertFalse(decide(stored: .finished, isFolded: true).showsTextAtOnce)
        XCTAssertFalse(decide(stored: .finished, showsWholeText: true, isFolded: true).showsTextAtOnce)
    }

    /// Still being written, a stored error, nothing stored: as a Transcribe tap has always shown them.
    func testUnfinishedIsAsBefore() {
        XCTAssertEqual(decide(stored: .pending, state: .expanded), self.asBefore)
        XCTAssertEqual(decide(stored: .error), self.asBefore)
        XCTAssertEqual(decide(stored: .none), self.asBefore)
    }

    /// Round videos are left as they are (the user, 2026-12-14).
    func testRoundVideoUnchanged() {
        XCTAssertEqual(decide(stored: .finished, isRoundVideo: true), self.asBefore)
        XCTAssertEqual(decide(stored: .finished, state: .expanded, isRoundVideo: true), self.asBefore)
    }

    /// Debug Settings ▸ "Speech: Re-transcribe Every Time" is for re-running: the button opens and closes.
    func testRetranscribeDebugUnchanged() {
        XCTAssertEqual(decide(stored: .finished, retranscribesEveryTime: true), self.asBefore)
    }

    /// Where no button is offered (a preview, view-once, a scheduled message, …) no text shows either.
    func testNoButtonNoTextAtOnce() {
        XCTAssertEqual(decide(stored: .finished, offersTranscribe: false), self.asBefore)
    }

    // MARK: The chevron

    /// One step a tap (the user, 2026-12-15): the whole text to its preview, the preview away.
    func testTheChevronFoldsOneStepATap() {
        XCTAssertEqual(TranscriptionAtOnce.fold(isPreview: false, hasPreview: true), .preview)
        XCTAssertEqual(TranscriptionAtOnce.fold(isPreview: true, hasPreview: true), .away)
    }

    /// A text short enough to show whole has no preview to fold to.
    func testAShortTextFoldsAwayAtOnce() {
        XCTAssertEqual(TranscriptionAtOnce.fold(isPreview: false, hasPreview: false), .away)
        XCTAssertEqual(TranscriptionAtOnce.fold(isPreview: true, hasPreview: false), .away)
    }
}
