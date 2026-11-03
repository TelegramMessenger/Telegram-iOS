import XCTest
import AccountContext
@testable import ChatInputDictation

final class ChatInputDictationCompositionTests: XCTestCase {
    private func composition(_ text: String) -> ChatInputDictationComposition {
        return ChatInputDictationComposition(initialState: ChatTextInputState(inputText: NSAttributedString(string: text)))
    }

    private func transcript(_ finalized: String, _ volatile: String = "") -> ChatInputDictationSession.Transcript {
        return ChatInputDictationSession.Transcript(finalized: finalized, volatile: volatile)
    }

    func testPrefixSeparatesFromExistingText() {
        XCTAssertEqual(self.composition("").prefix, "")
        XCTAssertEqual(self.composition("Hi").prefix, " ")
        XCTAssertEqual(self.composition("Hi ").prefix, "")
        XCTAssertEqual(self.composition("Hi\n").prefix, "")
    }

    func testWordsGoAfterExistingTextWithCaretAfterThem() {
        let composition = self.composition("Hi")
        let written = composition.written(self.transcript("  how are", " you"))
        XCTAssertEqual(written.state.content.plainText, "Hi how are you")
        XCTAssertEqual(written.text, "how are you")
        XCTAssertEqual(written.state.selectionRange, 14 ..< 14)
        XCTAssertEqual(composition.transcriptLocation, 3)
    }

    func testOnlyTheWordBeingSpokenIsVolatile() {
        let written = self.composition("").written(self.transcript("", "how are you"))
        XCTAssertEqual(written.volatileLength, 3)
    }

    func testNothingHeardLeavesTheTextAsItWas() {
        let written = self.composition("Hi").written(self.transcript(""))
        XCTAssertEqual(written.state.content.plainText, "Hi")
        XCTAssertEqual(written.text, "")
    }

    func testSendGoesWithWhateverTheFieldHolds() {
        let composition = self.composition("ok")
        let ending = composition.ending(transcript: self.transcript(""), ownsField: true, sendsWhenFinished: true, fieldText: "ok")
        XCTAssertEqual(ending, .init(sends: true, restoresInitialState: false, keepsDictatedText: false))
    }

    func testSendWithAnEmptyFieldSendsNothing() {
        let composition = self.composition("")
        let ending = composition.ending(transcript: self.transcript(""), ownsField: true, sendsWhenFinished: true, fieldText: " ")
        XCTAssertFalse(ending.sends)
        XCTAssertTrue(ending.restoresInitialState)
    }

    func testDictatedTextStaysWhileTheFieldIsOurs() {
        let ending = self.composition("").ending(transcript: self.transcript("hello"), ownsField: true, sendsWhenFinished: false, fieldText: "hello")
        XCTAssertEqual(ending, .init(sends: false, restoresInitialState: false, keepsDictatedText: true))
    }

    func testAFieldSomeoneElseChangedIsLeftAlone() {
        let composition = self.composition("draft")
        XCTAssertEqual(composition.ending(transcript: self.transcript(""), ownsField: false, sendsWhenFinished: false, fieldText: "typed"), .init(sends: false, restoresInitialState: false, keepsDictatedText: false))
        XCTAssertEqual(composition.ending(transcript: self.transcript("hello"), ownsField: false, sendsWhenFinished: false, fieldText: "typed"), .init(sends: false, restoresInitialState: false, keepsDictatedText: false))
    }
}
