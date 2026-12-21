import XCTest
import ChatInputDictation
@testable import ChatTextInputPanelNode

/// The live card over a locked voice recording: which words the voice draft's trim handles keep, the text shown for
/// them, what a resumed recording's tap has heard, how long the text waits for the recognizer, the language menu.
final class ChatInputDictationLiveModelTests: XCTestCase {
    private typealias Transcript = ChatInputDictationSession.Transcript
    private typealias Segment = ChatInputDictationSession.Transcript.Segment

    /// "Hello there friend." with each word's time: 0.2–0.6, 1.0–1.4, 2.0–2.6 s.
    private func threeWords() -> Transcript {
        let text = "Hello there friend."
        let ns = text as NSString
        return Transcript(finalized: text, volatile: "", segments: [
            Segment(range: ns.range(of: "Hello"), start: 0.2, end: 0.6),
            Segment(range: ns.range(of: "there"), start: 1.0, end: 1.4),
            Segment(range: ns.range(of: "friend"), start: 2.0, end: 2.6)
        ])
    }

    // MARK: - Kept words

    func testNoTrimKeepsEverything() {
        XCTAssertNil(chatInputDictationKeptSegments(self.threeWords(), trimRange: nil))
    }

    func testTranscriptWithoutTimesKeepsEverything() {
        let transcript = Transcript(finalized: "Hello there", volatile: "")
        XCTAssertNil(chatInputDictationKeptSegments(transcript, trimRange: 0.5 ..< 1.0))
    }

    func testTrimAroundAllWordsKeepsEverything() {
        XCTAssertNil(chatInputDictationKeptSegments(self.threeWords(), trimRange: 0.0 ..< 3.0))
    }

    func testWordGoesWhenItsMiddleIsCutOff() {
        // "Hello"'s middle is at 0.4 s: a trim from 0.5 s cuts it; "friend"'s at 2.3 s: a trim to 2.4 s keeps it.
        XCTAssertEqual(chatInputDictationKeptSegments(self.threeWords(), trimRange: 0.5 ..< 2.4), Set([1, 2]))
        XCTAssertEqual(chatInputDictationKeptSegments(self.threeWords(), trimRange: 0.0 ..< 2.2), Set([0, 1]))
    }

    // MARK: - The text shown

    func testAllWordsShowTheTranscript() {
        let built = chatInputDictationBuildText(self.threeWords(), kept: nil)
        XCTAssertEqual(built.text, "Hello there friend.")
        XCTAssertEqual(built.wordRanges[2], NSRange(location: 12, length: 6))
        // A word's piece runs up to the next word: "there " and, last, "friend.".
        XCTAssertEqual(built.pieceRanges[1], NSRange(location: 6, length: 6))
        XCTAssertEqual(built.pieceRanges[2], NSRange(location: 12, length: 7))
    }

    func testTrimmedOffFirstWordCapitalizesTheNext() {
        let built = chatInputDictationBuildText(self.threeWords(), kept: [1, 2])
        XCTAssertEqual(built.text, "There friend.")
        XCTAssertNil(built.wordRanges[0])
        XCTAssertEqual(built.wordRanges[1], NSRange(location: 0, length: 5))
        XCTAssertEqual(built.wordRanges[2], NSRange(location: 6, length: 6))
    }

    func testTrimmedOffLastWordDropsItsPiece() {
        XCTAssertEqual(chatInputDictationBuildText(self.threeWords(), kept: [0, 1]).text, "Hello there ")
        XCTAssertEqual(chatInputDictationKeptText(self.threeWords(), trimRange: 0.0 ..< 2.2), "Hello there")
    }

    func testLeadingSpacesAreDropped() {
        let text = "  Hello there"
        let ns = text as NSString
        let transcript = Transcript(finalized: text, volatile: "", segments: [
            Segment(range: ns.range(of: "Hello"), start: 0.2, end: 0.6),
            Segment(range: ns.range(of: "there"), start: 1.0, end: 1.4)
        ])
        let built = chatInputDictationBuildText(transcript, kept: nil)
        XCTAssertEqual(built.text, "Hello there")
        XCTAssertEqual(built.wordRanges[0], NSRange(location: 0, length: 5))
    }

    /// A segment that is not in the text (a stale one past its end) is not shown, and the others keep their indices,
    /// which are the kept segments' (the trim handles find words by them).
    func testSegmentOutsideTheTextKeepsTheOthersIndices() {
        let transcript = Transcript(finalized: "hello world", volatile: "", segments: [
            Segment(range: NSRange(location: 0, length: 5), start: 0.0, end: 0.4),
            Segment(range: NSRange(location: 40, length: 3), start: 0.5, end: 0.7),
            Segment(range: NSRange(location: 6, length: 5), start: 1.0, end: 1.4)
        ])
        let kept = chatInputDictationKeptSegments(transcript, trimRange: 0.8 ..< 2.0)
        XCTAssertEqual(kept, Set([2]))
        let built = chatInputDictationBuildText(transcript, kept: kept)
        XCTAssertEqual(built.text, "World")
        XCTAssertEqual(built.wordRanges[2], NSRange(location: 0, length: 5))
        XCTAssertNil(built.wordRanges[0])
        XCTAssertNil(built.wordRanges[1])
        XCTAssertEqual(chatInputDictationBuildText(transcript, kept: nil).text, "hello world")
    }

    func testFinalTextWithOtherWordsIsBuiltFromItsOwnSegments() {
        // The stop's file pass rewrote the text: two words where the live text had three. Only its own indices count.
        let text = "Hi friend"
        let ns = text as NSString
        let final = Transcript(finalized: text, volatile: "", segments: [
            Segment(range: ns.range(of: "Hi"), start: 0.2, end: 0.6),
            Segment(range: ns.range(of: "friend"), start: 2.0, end: 2.6)
        ])
        let kept = chatInputDictationKeptSegments(final, trimRange: 1.0 ..< 3.0)
        XCTAssertEqual(kept, Set([1]))
        XCTAssertEqual(chatInputDictationBuildText(final, kept: kept).text, "Friend")
    }

    // MARK: - A paused recording going on

    func testResumeTrimsOnlyWhenTheEndIsCut() {
        XCTAssertNil(chatInputDictationLiveResumeTrim(trimRange: nil, draftDuration: 5.0))
        XCTAssertNil(chatInputDictationLiveResumeTrim(trimRange: 1.0 ..< 5.0, draftDuration: 5.0))
        XCTAssertNil(chatInputDictationLiveResumeTrim(trimRange: 1.0 ..< 4.0, draftDuration: nil))
        XCTAssertEqual(chatInputDictationLiveResumeTrim(trimRange: 1.0 ..< 4.0, draftDuration: 5.0), 1.0 ..< 4.0)
    }

    func testSeedIsTrimmedOnlyWhenTheRecorderHoldsTheTrim() {
        // The handles moved after Undo gave the draft back: the chat made a recorder from the draft and trimmed it.
        XCTAssertEqual(chatInputDictationLiveSeedRange(trimRange: 1.0 ..< 4.0, draftDuration: 5.0, trimReachedRecorder: true), 1.0 ..< 4.0)
        // They did not: the recorder made when the recording goes on keeps the whole draft, and so does the tap.
        XCTAssertNil(chatInputDictationLiveSeedRange(trimRange: 1.0 ..< 4.0, draftDuration: 5.0, trimReachedRecorder: false))
    }

    /// `ManagedAudioRecorder.resume` trims the draft only when the handles cut its end (the tap is cut alike); a trim of the
    /// start alone stays with the recorder, and so do the words it cuts off the card.
    func testStartOnlyTrimStaysOffTheCardAfterResume() {
        let startOnly = chatInputDictationLiveTrimAfterResume(trimRange: 1.0 ..< 5.0, draftDuration: 5.0, trimReachedRecorder: true)
        XCTAssertEqual(startOnly?.lowerBound, 1.0)
        XCTAssertEqual(startOnly?.upperBound, .infinity)
        // The end cut: the recording is trimmed and the tap with it, nothing more to keep off.
        XCTAssertNil(chatInputDictationLiveTrimAfterResume(trimRange: 1.0 ..< 4.0, draftDuration: 5.0, trimReachedRecorder: true))
        XCTAssertNil(chatInputDictationLiveTrimAfterResume(trimRange: nil, draftDuration: 5.0, trimReachedRecorder: true))
        XCTAssertNil(chatInputDictationLiveTrimAfterResume(trimRange: 0.0 ..< 5.0, draftDuration: 5.0, trimReachedRecorder: true))
        // A recorder made from the draft that never got the trim keeps the whole draft.
        XCTAssertNil(chatInputDictationLiveTrimAfterResume(trimRange: 1.0 ..< 5.0, draftDuration: 5.0, trimReachedRecorder: false))
        // Its open end never reaches the tap (`cut` and `seed` turn the bounds into sample counts): a resume or a seed
        // with it trims nothing, and so does another resume after it.
        XCTAssertNil(chatInputDictationLiveResumeTrim(trimRange: 1.0 ..< .infinity, draftDuration: 5.0))
        XCTAssertNil(chatInputDictationLiveSeedRange(trimRange: 1.0 ..< .infinity, draftDuration: 5.0, trimReachedRecorder: true))
        XCTAssertEqual(chatInputDictationLiveTrimAfterResume(trimRange: 1.0 ..< .infinity, draftDuration: 5.0, trimReachedRecorder: true)?.upperBound, .infinity)
    }

    /// Heard again from the start after a pause, the recognizer's text waits behind what was shown (on the card, and in
    /// the field after Edit or Enhance) until it has caught up, or is its last.
    func testTextHeldUntilTheReplayCatchesUp() {
        XCTAssertTrue(chatInputDictationLiveHoldsText(heldWordCount: 3, text: "one two", isFinal: false))
        XCTAssertFalse(chatInputDictationLiveHoldsText(heldWordCount: 3, text: "one two three", isFinal: false))
        XCTAssertFalse(chatInputDictationLiveHoldsText(heldWordCount: 3, text: "one", isFinal: true))
        XCTAssertFalse(chatInputDictationLiveHoldsText(heldWordCount: nil, text: "", isFinal: false))
    }

    /// A held text let go (the card's `heldText`, the field's `heldWordCount`) comes in as a whole (the crossfade, no
    /// word typed in again) when a replacement was held meanwhile (the stand-in's hand-over) or when it parts from the
    /// text shown before that text's last word (tinyasr's text over Apple's after Record more); otherwise as dictated
    /// words do (it grows, or only its unsure last word changes). Nothing shown: a first burst types in.
    func testAReleasedTextComesInAsAWholeWhenItPartsBeforeTheLastWord() {
        func asWhole(_ shown: String, _ text: String, replaces: Bool = false) -> Bool {
            return chatInputDictationLiveReleaseReplacesText(shownText: shown, text: text, replacesText: replaces)
        }
        XCTAssertFalse(asWhole("One two three", "One two three four"))
        XCTAssertFalse(asWhole("One two three", "One two tree four"))
        XCTAssertFalse(asWhole("One two three", "One two"))
        XCTAssertFalse(asWhole("One two three ", " One  two\nthree four"))
        XCTAssertTrue(asWhole("One two three", "One too three four"))
        XCTAssertTrue(asWhole("Hello world again", "Hello, world again"))
        XCTAssertTrue(asWhole("One two three", "Uno dos tres cuatro"))
        XCTAssertTrue(asWhole("One two three", "One two three four", replaces: true))
        XCTAssertFalse(asWhole("", "One two", replaces: true))
        XCTAssertFalse(asWhole("  ", "One two"))
        XCTAssertFalse(asWhole("One", "Two three"))
    }

    /// The card's update against its hold (`showLiveTranscript`): held while the recognizer hasn't caught up; let go by
    /// the release rule over the text shown at the hold's end, and also at the first update after the hold's timer let
    /// it go with nothing caught up yet (the review of stand-in fix pass 2, M2: that update was typed in from the first
    /// difference, its words going and coming back); any other update as it says.
    func testTheFirstUpdateAfterTheHoldTimedOutComesInByTheReleaseRule() {
        func update(held: Int? = nil, timedOut: Bool = false, _ shown: String, _ text: String, isFinal: Bool = false, replaces: Bool = false) -> Bool? {
            return chatInputDictationLiveUpdateReplacesText(heldWordCount: held, releasedByTimer: timedOut, shownText: shown, text: text, isFinal: isFinal, replacesText: replaces)
        }
        // Held.
        XCTAssertNil(update(held: 3, "Apple words three", "Ours too"))
        XCTAssertNil(update(held: 3, timedOut: true, "Apple words three", "Ours too"))
        // The hold's end.
        XCTAssertEqual(update(held: 3, "Apple words three", "Ours too three four"), true)
        XCTAssertEqual(update(held: 3, "Apple words three", "Ours", isFinal: true), true)
        XCTAssertEqual(update(held: 3, "One two three", "One two three four"), false)
        // After the timer let the hold go: compared with the text shown, as at the hold's end.
        XCTAssertEqual(update(timedOut: true, "Apple words three", "Ours too"), true)
        XCTAssertEqual(update(timedOut: true, "Apple words three", "Apple words tree"), false)
        XCTAssertEqual(update(timedOut: true, "One two three", "One two three four"), false)
        XCTAssertEqual(update(timedOut: true, "", "One two"), false)
        // Any other update: as it says.
        XCTAssertEqual(update("Apple words three", "Ours too"), false)
        XCTAssertEqual(update("Apple words three", "Ours too", replaces: true), true)
    }

    func testStartOnlyTrimKeepsTheFirstWordOffWordsAfterTheDraftOn() {
        // Resumed: "friend" was said after the draft's end (2.4 s) and stays.
        let trim = chatInputDictationLiveTrimAfterResume(trimRange: 0.8 ..< 2.0, draftDuration: 2.0, trimReachedRecorder: true)
        XCTAssertEqual(chatInputDictationKeptText(self.threeWords(), trimRange: trim), "There friend.")
    }

    // MARK: - Edit or Enhance under a trim

    /// Only a trim that cuts the end makes the text a finished one: under a cut of the start alone (a resumed recording,
    /// while it goes on and after it pauses again, before its draft is in) the words being said still come, and the
    /// recognizer goes on in the field with the words before the cut kept off.
    func testTakeInFollowsTheRecognizerUnlessTheTrimCutsTheEnd() {
        XCTAssertEqual(chatInputDictationLiveTakeIn(trimRange: nil), .following)
        XCTAssertEqual(chatInputDictationLiveTakeIn(trimRange: 1.0 ..< 4.0), .keptText)
        XCTAssertEqual(chatInputDictationLiveTakeIn(trimRange: 1.0 ..< .infinity), .followingFrom(start: 1.0))
    }

    func testRecognizersTextUnderAStartCutKeepsItsUnsureEnd() {
        // "Hello there friend", "friend" still unsure.
        let text = "Hello there friend"
        let ns = text as NSString
        let transcript = Transcript(finalized: "Hello there ", volatile: "friend", segments: [
            Segment(range: ns.range(of: "Hello"), start: 0.2, end: 0.6),
            Segment(range: ns.range(of: "there"), start: 1.0, end: 1.4),
            Segment(range: ns.range(of: "friend"), start: 2.0, end: 2.6)
        ])
        let cut = chatInputDictationLiveTranscript(transcript, from: 0.8)
        XCTAssertEqual(cut.text, "There friend")
        XCTAssertEqual(cut.finalized, "There ")
        XCTAssertEqual(cut.volatile, "friend")
        let cutText = cut.text as NSString
        XCTAssertEqual(cut.segments.map { cutText.substring(with: $0.range) }, ["There", "friend"])
        // The words keep their times: the card's trim and the recognizer's both count from the recording's start.
        XCTAssertEqual(cut.segments.map(\.start), [1.0, 2.0])
        // Nothing said before the cut: as it is.
        XCTAssertEqual(chatInputDictationLiveTranscript(transcript, from: 0.1), transcript)
        // All of it before the cut (heard again from the start, the recognizer has not got past it yet): nothing.
        XCTAssertEqual(chatInputDictationLiveTranscript(transcript, from: 5.0).text, "")
    }

    // MARK: - A long recording heard again

    func testTranscriptOfATrimmedRecordingCountsFromTheTrimsStart() {
        let trimmed = chatInputDictationLiveTranscript(self.threeWords(), keeping: 0.8 ..< 2.4)
        XCTAssertEqual(trimmed.text, "There friend.")
        XCTAssertEqual(trimmed.segments.map(\.range), [NSRange(location: 0, length: 5), NSRange(location: 6, length: 6)])
        XCTAssertEqual(trimmed.segments.count, 2)
        for (segment, expected) in zip(trimmed.segments, [(0.2, 0.6), (1.2, 1.8)]) {
            XCTAssertEqual(segment.start, expected.0, accuracy: 0.0001)
            XCTAssertEqual(segment.end, expected.1, accuracy: 0.0001)
        }
    }

    /// "One two three. Four" said at 10, 60, 130 and 150 s; a recognizer started over hears from 140 s on.
    private func longEarlier() -> Transcript {
        let text = "One two three. Four"
        let ns = text as NSString
        return Transcript(finalized: text, volatile: "", segments: [
            Segment(range: ns.range(of: "One"), start: 10.0, end: 10.4),
            Segment(range: ns.range(of: "two"), start: 60.0, end: 60.4),
            Segment(range: ns.range(of: "three"), start: 130.0, end: 130.4),
            Segment(range: ns.range(of: "Four"), start: 150.0, end: 150.4)
        ])
    }

    func testRecognizerThatMissedTheStartKeepsTheWordsWrittenForIt() {
        let heardText = "Four five"
        let heardNS = heardText as NSString
        let heard = Transcript(finalized: "Four ", volatile: "five", segments: [
            Segment(range: heardNS.range(of: "Four"), start: 150.0, end: 150.4),
            Segment(range: heardNS.range(of: "five"), start: 170.0, end: 170.4)
        ])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.longEarlier(), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "One two three. Four five")
        // The heard part is still unsure where it was.
        XCTAssertEqual(joined.volatile, "five")
        let ns = joined.text as NSString
        XCTAssertEqual(joined.segments.map { ns.substring(with: $0.range) }, ["One", "two", "three", "Four", "five"])
        XCTAssertEqual(joined.segments.map(\.start), [10.0, 60.0, 130.0, 150.0, 170.0])
    }

    func testNothingHeardYetKeepsTheEarlierWordsBeforeTheWindow() {
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.longEarlier(), heard: Transcript(finalized: "", volatile: ""), heardFrom: 140.0)
        XCTAssertEqual(joined.text, "One two three.")
        XCTAssertEqual(joined.segments.count, 3)
    }

    func testRecognizerThatHeardEverythingIsTakenAsItIs() {
        let heard = self.threeWords()
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: self.longEarlier(), heard: heard, heardFrom: 0.0), heard)
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: nil, heard: heard, heardFrom: 140.0), heard)
        // Earlier words without times can't be told apart: the recognizer's.
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: Transcript(finalized: "One two", volatile: ""), heard: heard, heardFrom: 140.0), heard)
    }

    /// A transcript from words and their times, the text the words joined by spaces unless `text` is given.
    private func transcript(_ words: [(String, Double, Double)], text: String? = nil) -> Transcript {
        let text = text ?? words.map(\.0).joined(separator: " ")
        let ns = text as NSString
        var segments: [Segment] = []
        var location = 0
        for (word, start, end) in words {
            let range = ns.range(of: word, range: NSRange(location: location, length: ns.length - location))
            segments.append(Segment(range: range, start: start, end: end))
            location = NSMaxRange(range)
        }
        return Transcript(finalized: text, volatile: "", segments: segments)
    }

    /// "We went to the market and something", "something" said 139.6–140.3 s.
    private func seamEarlier(somethingStart: Double = 139.6, somethingEnd: Double = 140.3, text: String? = nil) -> Transcript {
        return self.transcript([("We", 130.0, 130.2), ("went", 130.3, 130.5), ("to", 130.6, 130.7), ("the", 130.8, 130.9), ("market", 131.0, 131.4), ("and", 139.0, 139.3), ("something", somethingStart, somethingEnd)], text: text)
    }

    private func joinedWords(_ transcript: Transcript) -> [String] {
        let ns = transcript.text as NSString
        return transcript.segments.map { ns.substring(with: $0.range) }
    }

    /// A recognizer started over at 140 s hears only the end of a word said across that moment: its piece of the word goes,
    /// the word written before stays.
    func testFragmentOfAWordAcrossTheBoundaryGoes() {
        let heard = self.transcript([("Ing", 140.0, 140.3), ("then", 140.5, 140.8), ("more", 141.0, 141.3)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.seamEarlier(), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market and something then more")
        XCTAssertEqual(self.joinedWords(joined), ["We", "went", "to", "the", "market", "and", "something", "then", "more"])
        XCTAssertEqual(joined.segments.map(\.start).suffix(3), [139.6, 140.5, 141.0])
    }

    /// The same when most of the word is past the boundary: started before it, it is the earlier recognizer's whole word,
    /// and the new one's is only its end.
    func testWordStartedBeforeTheBoundaryIsKeptWhole() {
        let heard = self.transcript([("Thing", 140.0, 140.5), ("then", 140.7, 141.0)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.seamEarlier(somethingStart: 139.8, somethingEnd: 140.5), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market and something then")
    }

    /// Everything the new recognizer wrote is a piece of a word kept from before: nothing heard past it yet.
    func testOnlyAFragmentHeardKeepsTheEarlierWords() {
        let heard = self.transcript([("Ing", 140.0, 140.3)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.seamEarlier(), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market and something")
        XCTAssertEqual(joined.segments.count, 7)
    }

    /// The new recognizer starts its text with a capital: in the middle of a sentence it goes on in lowercase.
    func testTailGoesOnTheSentenceInLowercase() {
        let earlier = self.transcript([("We", 130.0, 130.2), ("went", 130.3, 130.5), ("to", 130.6, 130.7), ("the", 130.8, 130.9), ("market", 131.0, 131.4), ("and", 139.0, 139.3)])
        func join(_ heard: Transcript) -> String {
            return chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0).text
        }
        XCTAssertEqual(join(self.transcript([("Bought", 140.2, 140.6), ("apples", 140.7, 141.1)])), "We went to the market and bought apples")
        // An acronym, and "I", keep their capitals.
        XCTAssertEqual(join(self.transcript([("NASA", 140.2, 140.6), ("called", 140.7, 141.1)])), "We went to the market and NASA called")
        XCTAssertEqual(join(self.transcript([("I", 140.2, 140.3), ("think", 140.4, 140.8)])), "We went to the market and I think")
        XCTAssertEqual(join(self.transcript([("I'm", 140.2, 140.4), ("sure", 140.5, 140.8)])), "We went to the market and I'm sure")
        // The unsure end stays where it was.
        var unsure = self.transcript([("Bought", 140.2, 140.6), ("apples", 140.7, 141.1)])
        unsure.finalized = "Bought "
        unsure.volatile = "apples"
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: unsure, heardFrom: 140.0)
        XCTAssertEqual(joined.finalized, "We went to the market and bought ")
        XCTAssertEqual(joined.volatile, "apples")
    }

    /// After the end of a sentence the capital is the sentence's.
    func testTailAfterASentenceEndKeepsItsCapital() {
        let earlier = self.transcript([("We", 130.0, 130.2), ("went", 130.3, 130.5), ("to", 130.6, 130.7), ("the", 130.8, 130.9), ("market", 131.0, 131.4)], text: "We went to the market.")
        let heard = self.transcript([("Bought", 140.2, 140.6), ("apples", 140.7, 141.1)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0).text, "We went to the market. Bought apples")
        XCTAssertTrue(chatInputDictationEndsSentence("Was it there?"))
        XCTAssertTrue(chatInputDictationEndsSentence("Well…"))
        XCTAssertTrue(chatInputDictationEndsSentence("我们去了市场。"))
        XCTAssertTrue(chatInputDictationEndsSentence("真的吗？"))
        XCTAssertTrue(chatInputDictationEndsSentence("هل أنت هناك؟"))
        XCTAssertTrue(chatInputDictationEndsSentence("He said \u{201C}go.\u{201D}"))
        XCTAssertTrue(chatInputDictationEndsSentence(""))
        XCTAssertFalse(chatInputDictationEndsSentence("and"))
        XCTAssertFalse(chatInputDictationEndsSentence("Hello,"))
    }

    /// The new recognizer ended a sentence with the piece of the word it heard: the sentence ends there, and the next one
    /// keeps its capital.
    func testFragmentThatEndedASentenceKeepsTheNextCapital() {
        let heard = self.transcript([("ing", 140.0, 140.3), ("Then", 140.5, 140.8), ("more", 141.0, 141.3)], text: "ing. Then more")
        let joined = chatInputDictationLiveJoinedTranscript(earlier: self.seamEarlier(), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market and something. Then more")
        XCTAssertEqual(self.joinedWords(joined).suffix(3), ["something", "Then", "more"])
        // The earlier text's comma there gives way to the period.
        let afterComma = chatInputDictationLiveJoinedTranscript(earlier: self.seamEarlier(text: "We went to the market and something,"), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(afterComma.text, "We went to the market and something. Then more")
        XCTAssertEqual(self.joinedWords(afterComma).suffix(3), ["something", "Then", "more"])
    }

    // MARK: - The seam in tinyasr's shape

    // tinyasr times a word on 40 ms frames: from its first emission less 0.32 s (never before the previous word's end, a
    // stream's first word never before where its audio starts) to its last emission's frame less the same, unvoiced frames
    // off both ends, and a word less than 120 ms after the one before makes that one's end touch it
    // (third-party/tinyasr/tinyasr/src/text.rs, `spans`). A word's text carries its punctuation ("market,"). The earlier
    // recognizer heard the whole recording and went on past 140 s; the new one hears from 140 s on.

    /// "We went to the market, and something …", "something" said up to `somethingEnd` (`somethingText` its text), then
    /// what the earlier recognizer heard after it.
    private func tinySeamEarlier(somethingText: String = "something", somethingEnd: Double, after: [(String, Double, Double)]) -> Transcript {
        return self.transcript([("We", 130.0, 130.2), ("went", 130.2, 130.48), ("to", 130.48, 130.6), ("the", 130.6, 130.72), ("market,", 130.72, 131.2), ("and", 138.8, 139.16), (somethingText, 139.16, somethingEnd)] + after)
    }

    /// Nothing of a joined word is a space: a word's range does not run into what follows it.
    private func assertNoSegmentCoversASpace(_ transcript: Transcript, file: StaticString = #filePath, line: UInt = #line) {
        let ns = transcript.text as NSString
        for segment in transcript.segments {
            XCTAssertLessThanOrEqual(NSMaxRange(segment.range), ns.length, file: file, line: line)
            let word = ns.substring(with: segment.range)
            XCTAssertNil(word.rangeOfCharacter(from: .whitespacesAndNewlines), "\"\(word)\"", file: file, line: line)
        }
    }

    /// The new recognizer heard the last 120 ms of "something" and wrote nothing for it: its first word, "then", starts
    /// where its audio does, before the earlier recognizer's "something" ends (that one's "then" was put after it). A real
    /// word: it ends two frames past "something" (the least a real word did in the measured seams, the recognizers' frames
    /// in phase).
    func testRealWordRightAfterTheBoundaryIsKept() {
        let earlier = self.tinySeamEarlier(somethingEnd: 140.12, after: [("then", 140.12, 140.28), ("more.", 140.28, 140.6)])
        let heard = self.transcript([("Then", 140.0, 140.2), ("more.", 140.2, 140.6)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market, and something then more.")
        XCTAssertEqual(self.joinedWords(joined).suffix(3), ["something", "then", "more."])
        self.assertNoSegmentCoversASpace(joined)
    }

    /// The new recognizer wrote the end of "something" as a word of its own, ending with it or a frame later (as most
    /// pieces and twins did in the measured seams): it goes.
    func testFragmentOfTheStraddlingWordGoes() {
        let earlier = self.tinySeamEarlier(somethingEnd: 140.32, after: [("then", 140.32, 140.6), ("more.", 140.6, 141.0)])
        let heard = self.transcript([("Thing", 140.0, 140.36), ("then", 140.36, 140.6), ("more.", 140.6, 141.0)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0).text, "We went to the market, and something then more.")
        // Its unvoiced first frames trimmed off, the piece starts past the boundary: it still ends with the word.
        let trimmed = self.transcript([("Thing", 140.24, 140.32), ("then", 140.32, 140.6), ("more.", 140.6, 141.0)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: trimmed, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market, and something then more.")
        self.assertNoSegmentCoversASpace(joined)
        // The duplicate the seam accepts: a word ending two frames past "something" is kept, a piece of it or not (as
        // many real words as twins ended there in the measured seams, and a word dropped is lost for good).
        let late = self.transcript([("Thing", 140.0, 140.4), ("then", 140.4, 140.6), ("more.", 140.6, 141.0)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: late, heardFrom: 140.0).text, "We went to the market, and something thing then more.")
    }

    /// "something," ended 40 ms past the boundary, and the new recognizer wrote the whole word again from that much: its
    /// twin ends where it does (a frame later) and goes.
    func testTwinOfAWordEndingJustPastTheBoundaryGoes() {
        let earlier = self.tinySeamEarlier(somethingText: "something,", somethingEnd: 140.04, after: [("then", 140.04, 140.4), ("more.", 140.4, 140.8)])
        let heard = self.transcript([("Something,", 140.0, 140.08), ("then", 140.08, 140.4), ("more.", 140.4, 140.8)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market, and something, then more.")
        XCTAssertEqual(self.joinedWords(joined).suffix(3), ["something,", "then", "more."])
        self.assertNoSegmentCoversASpace(joined)
    }

    /// The piece the new recognizer wrote ended a sentence: its period takes the place of the comma inside "something,"'s
    /// range, and that range stays the word ("something.", not the space after it).
    func testSentenceEndCarriedOverTheCommaInsideTheWord() {
        let earlier = self.tinySeamEarlier(somethingText: "something,", somethingEnd: 140.32, after: [("then", 140.32, 140.6), ("more.", 140.6, 141.0)])
        let heard = self.transcript([("ing.", 140.0, 140.32), ("Then", 140.32, 140.6), ("more.", 140.6, 141.0)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market, and something. Then more.")
        XCTAssertEqual(self.joinedWords(joined).suffix(3), ["something.", "Then", "more."])
        self.assertNoSegmentCoversASpace(joined)
    }

    /// The last earlier word ends at the boundary (its end stretched there to touch the word after it, which starts
    /// with the new recognizer's audio): the new recognizer heard none of it, and a word of one frame (a short word
    /// before a pause) at its start is a real one.
    func testEarlierWordEndedBeforeTheBoundaryDropsNothing() {
        let earlier = self.transcript([("We", 139.0, 139.2), ("went", 139.2, 139.48), ("there.", 139.48, 140.0), ("Yes.", 140.0, 140.04)])
        let heard = self.transcript([("Yes.", 140.0, 140.04), ("Then", 140.6, 141.0), ("more.", 141.0, 141.3)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0).text, "We went there. Yes. Then more.")
    }

    /// tinyasr's times are float32 (`spans`): a word on the boundary's frame can be a hair either side of it, past 140 s
    /// by some 1e-5 s. Ending there, or starting there, it is not a word the new recognizer heard only part of.
    func testWordOnTheBoundaryIsTakenAsOnItWhateverItsTimesRounding() {
        let heard = self.transcript([("Yes.", 140.0, 140.04), ("Then", 140.04, 140.12), ("more.", 140.12, 140.4)])
        // "there." ends a hair past the boundary.
        let endPast = self.transcript([("We", 139.0, 139.2), ("went", 139.2, 139.48), ("there.", 139.48, 140.00001), ("Yes.", 140.00001, 140.04)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: endPast, heard: heard, heardFrom: 140.0).text, "We went there. Yes. Then more.")
        // "Yes." starts a hair before it: the new recognizer heard all of it.
        let startBefore = self.transcript([("We", 139.0, 139.2), ("went", 139.2, 139.48), ("there.", 139.48, 139.99999), ("Yes.", 139.99999, 140.04)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: startBefore, heard: heard, heardFrom: 140.0).text, "We went there. Yes. Then more.")
    }

    /// The loss the seam accepts: the earlier word's end stretched past the boundary to touch a one-frame word after it
    /// (tinyasr closes gaps under 120 ms), the new recognizer's one-frame word ends within the tolerance of it, as a twin
    /// of the earlier word would, and goes, though it is a real one. Nothing in the times tells the two apart (the window
    /// gate does not: the earlier word does reach into the window).
    func testOneFrameWordRightAfterAStretchedEndGoes() {
        let earlier = self.transcript([("We", 139.0, 139.2), ("went", 139.2, 139.48), ("there.", 139.48, 140.04), ("Yes.", 140.04, 140.08)])
        let heard = self.transcript([("Yes.", 140.0, 140.08), ("Then", 140.6, 141.0), ("more.", 141.0, 141.3)])
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0).text, "We went there. Then more.")
    }

    /// Every word the new recognizer wrote so far is a piece of the earlier word, and the piece ended a sentence: the
    /// earlier word ends it (its comma giving way to the period).
    func testOnlyAPieceThatEndedASentenceHeardCarriesItsPeriod() {
        let heard = self.transcript([("ing.", 140.0, 140.32)])
        let earlier = self.tinySeamEarlier(somethingEnd: 140.32, after: [("Then", 140.32, 140.6)])
        let joined = chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: heard, heardFrom: 140.0)
        XCTAssertEqual(joined.text, "We went to the market, and something.")
        XCTAssertEqual(self.joinedWords(joined).suffix(2), ["and", "something"])
        let afterComma = chatInputDictationLiveJoinedTranscript(earlier: self.tinySeamEarlier(somethingText: "something,", somethingEnd: 140.32, after: [("Then", 140.32, 140.6)]), heard: heard, heardFrom: 140.0)
        XCTAssertEqual(afterComma.text, "We went to the market, and something.")
        XCTAssertEqual(self.joinedWords(afterComma).suffix(2), ["and", "something."])
        self.assertNoSegmentCoversASpace(afterComma)
        // Nothing heard yet: the earlier words as they were.
        XCTAssertEqual(chatInputDictationLiveJoinedTranscript(earlier: earlier, heard: Transcript(finalized: "", volatile: ""), heardFrom: 140.0).text, "We went to the market, and something")
    }

    // MARK: - Sending the card's text over its voice draft

    func testSendOutcome() {
        func outcome(fieldIsEmpty: Bool = false, isEnqueued: Bool = false, isRefused: Bool = false, isRewritingToSend: Bool = false, isSlowMode: Bool = false, isScheduledMessages: Bool = false, waited: Double = 0.8) -> ChatInputDictationLiveSendOutcome {
            return chatInputDictationLiveSendOutcome(fieldIsEmpty: fieldIsEmpty, isEnqueued: isEnqueued, isRefused: isRefused, isRewritingToSend: isRewritingToSend, isSlowMode: isSlowMode, isScheduledMessages: isScheduledMessages, waited: waited)
        }
        // The chat refused it once asked (in slow mode, a text it splits in several or one with a forward; nowhere to
        // send it): stopped, at once, however soon after the press.
        XCTAssertEqual(outcome(isRefused: true), .kept)
        XCTAssertEqual(outcome(isRefused: true, waited: 0.0), .kept)
        XCTAssertEqual(outcome(isRefused: true, isRewritingToSend: true), .kept)
        // A refused send whose field emptied anyway (the chat's clear armed for the send fired): still stopped, the voice
        // offered back; a send of the same text taken after the refusal went.
        XCTAssertEqual(outcome(fieldIsEmpty: true, isRefused: true), .kept)
        XCTAssertEqual(outcome(isEnqueued: true, isRefused: true), .sent)
        XCTAssertEqual(outcome(fieldIsEmpty: true, isEnqueued: true, isRefused: true), .sent)
        // The field emptied, or the chat handed the message over to be sent, however late the field empties: it went.
        XCTAssertEqual(outcome(fieldIsEmpty: true), .sent)
        XCTAssertEqual(outcome(isEnqueued: true), .sent)
        XCTAssertEqual(outcome(fieldIsEmpty: true, isRewritingToSend: true), .sent)
        // Still being rewritten to be sent: it waits, however long.
        XCTAssertEqual(outcome(isRewritingToSend: true, waited: 10.0), .pending)
        // Slow mode refuses it, a scheduled-messages chat asks for the time first: stopped, at once.
        XCTAssertEqual(outcome(isSlowMode: true), .kept)
        XCTAssertEqual(outcome(isScheduledMessages: true), .kept)
        // A slow send (a chat far up its history, a slow device) is no sign of a stopped one: it waits.
        XCTAssertEqual(outcome(waited: 0.8), .pending)
        XCTAssertEqual(outcome(waited: 2.0), .pending)
        // Not handed over long after the press and still in the field: a prompt holds it (a paid chat's confirmation).
        XCTAssertEqual(outcome(waited: chatInputDictationLiveSendStopWait), .kept)
    }

    // MARK: - The caret of a text taken into the field

    func testSelectionKeepsItsPlaceAsTheFinalTextComesIn() {
        // Before the change, after it, and inside a changed word.
        XCTAssertEqual(chatInputDictationMapSelection(2 ..< 2, from: "Hello wrld", to: "Hello world"), 2 ..< 2)
        XCTAssertEqual(chatInputDictationMapSelection(10 ..< 10, from: "Hello wrld", to: "Hello world"), 11 ..< 11)
        XCTAssertEqual(chatInputDictationMapSelection(8 ..< 8, from: "Hello wrold", to: "Hello world"), 9 ..< 9)
        // At the start of a changed word it stays before it; at the end of a text that grew, it is at the new end.
        XCTAssertEqual(chatInputDictationMapSelection(0 ..< 0, from: "hello", to: "Hello"), 0 ..< 0)
        XCTAssertEqual(chatInputDictationMapSelection(5 ..< 5, from: "Hello", to: "Hello there"), 11 ..< 11)
        // A range maps both its ends.
        XCTAssertEqual(chatInputDictationMapSelection(0 ..< 10, from: "Hello wrld", to: "Hello world"), 0 ..< 11)
        XCTAssertEqual(chatInputDictationMapSelection(3 ..< 3, from: "Hello", to: "Hello"), 3 ..< 3)
    }

    func testHoldGrowsWithWhatIsHeardAgain() {
        XCTAssertEqual(chatInputDictationLiveHoldDuration(heardDuration: nil), 2.0, accuracy: 0.001)
        XCTAssertEqual(chatInputDictationLiveHoldDuration(heardDuration: 10.0), 5.0, accuracy: 0.001)
        XCTAssertEqual(chatInputDictationLiveHoldDuration(heardDuration: 300.0), 20.0, accuracy: 0.001)
    }

    func testWordCount() {
        XCTAssertEqual(chatInputDictationWordCount(""), 0)
        XCTAssertEqual(chatInputDictationWordCount("  one two\nthree  "), 3)
    }

    /// The user, 2026-11-26: in a chat whose user doesn't accept voice messages, a long press on the greyed mic starts
    /// a pinned recording, only where the composer can dictate (elsewhere, the tooltip as before).
    func testAGreyedMicRecordsOnlyWhereVoiceIsForbiddenAndDictationIsOn() {
        XCTAssertTrue(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: false, canDictate: true))
        XCTAssertFalse(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: false, canDictate: false))
        XCTAssertFalse(chatInputDictationRecordsWhileVoiceForbidden(voiceMessagesAvailable: true, canDictate: true))
    }

    /// Issue #360: send once is offered in a private chat with another user, not a bot, without paid messages, and not
    /// where the user doesn't accept voice messages: the recording there is dictation's, its voice never sent.
    func testSendOnceIsOfferedOnlyWhereTheVoiceCanBeSent() {
        XCTAssertTrue(chatInputRecordingOffersViewOnce(isOtherUser: true, isBot: false, paysForMessages: false, voiceMessagesAvailable: true))
        XCTAssertFalse(chatInputRecordingOffersViewOnce(isOtherUser: true, isBot: false, paysForMessages: false, voiceMessagesAvailable: false))
        XCTAssertFalse(chatInputRecordingOffersViewOnce(isOtherUser: false, isBot: false, paysForMessages: false, voiceMessagesAvailable: true))
        XCTAssertFalse(chatInputRecordingOffersViewOnce(isOtherUser: true, isBot: true, paysForMessages: false, voiceMessagesAvailable: true))
        XCTAssertFalse(chatInputRecordingOffersViewOnce(isOtherUser: true, isBot: false, paysForMessages: true, voiceMessagesAvailable: true))
    }

    /// There, stopping (or pausing) takes the card's text into the field and drops the audio; the send arrow sends the
    /// text; with nothing heard, the recording is discarded.
    func testAForbiddenVoiceRecordingEndsInTextOrNothing() {
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.stop, hasText: true, isHearing: true), .takeIntoField)
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.send, hasText: true, isHearing: true), .sendText)
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.stop, hasText: false, isHearing: false), .discard)
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.send, hasText: false, isHearing: false), .discard)
    }

    /// The review of 38914d642c: speech the recognizer hasn't written yet (its latency, or its model still downloading)
    /// isn't nothing heard. Stopped or sent then, the recording goes and the card waits for the recognizer's last word:
    /// its text goes into the field, or, with none, the recording is simply dismissed (the user, 2026-11-26).
    func testSpeechNotWrittenYetWaitsForTheRecognizer() {
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.stop, hasText: false, isHearing: true), .awaitText)
        XCTAssertEqual(chatInputDictationForbiddenVoiceAction(.send, hasText: false, isHearing: true), .awaitText)
    }

    /// The user, 2026-11-26: "if we recognized no text or only whitespace, then there should be no recognized-text UI".
    /// The recognizer's last word with no text: the card goes (over a voice draft, the draft keeps its own controls; in a
    /// chat that doesn't accept voice, the recording was dismissed). With text, a card waiting to go into the field goes
    /// there; any other stays.
    func testAFinishedDictationWithNoTextHasNoCard() {
        XCTAssertEqual(chatInputDictationLiveFinalAction(hasText: false, awaitsText: false), .endCard)
        XCTAssertEqual(chatInputDictationLiveFinalAction(hasText: false, awaitsText: true), .endCard)
        XCTAssertEqual(chatInputDictationLiveFinalAction(hasText: true, awaitsText: true), .takeIntoField)
        XCTAssertEqual(chatInputDictationLiveFinalAction(hasText: true, awaitsText: false), .keepCard)
    }

    // MARK: - When a card comes up

    func testLockedRecordingWithoutCardStartsOne() {
        XCTAssertTrue(chatInputDictationLiveStarts(isLocked: true, hasCard: false, resumesUnheardDraft: false, cardEndedForRecorder: false))
        XCTAssertFalse(chatInputDictationLiveStarts(isLocked: false, hasCard: false, resumesUnheardDraft: false, cardEndedForRecorder: false))
        XCTAssertFalse(chatInputDictationLiveStarts(isLocked: true, hasCard: true, resumesUnheardDraft: false, cardEndedForRecorder: false))
    }

    func testDraftNoCardHeardIsNotWrittenOut() {
        XCTAssertFalse(chatInputDictationLiveStarts(isLocked: true, hasCard: false, resumesUnheardDraft: true, cardEndedForRecorder: false))
    }

    /// A card whose session failed (offline, the models can't download) goes, and the recording goes on locked: the
    /// next layout must not bring up another one, which would fail the same way, over and over.
    func testCardThatWentDoesNotComeBackForTheSameRecording() {
        XCTAssertFalse(chatInputDictationLiveStarts(isLocked: true, hasCard: false, resumesUnheardDraft: false, cardEndedForRecorder: true))
    }

    // MARK: - The language menu

    func testMenuChecksTheFirstCandidateBeforeAnythingIsHeard() {
        let menu = chatInputDictationLanguageMenu(candidates: ["en-US", "ru-RU"], picked: nil, heard: nil, transcribed: ["en", "ru"])
        XCTAssertEqual(menu, [
            ChatInputDictationLanguageMenuItem(identifier: "en-US", isChecked: true),
            ChatInputDictationLanguageMenuItem(identifier: "ru-RU", isChecked: false)
        ])
    }

    func testMenuChecksTheLanguageHeardAndListsOneOutsideTheCandidates() {
        // tinylid switched to Portuguese, which no candidate was.
        let menu = chatInputDictationLanguageMenu(candidates: ["en-US", "ru-RU"], picked: nil, heard: "pt-BR", transcribed: ["en", "pt", "ru"])
        XCTAssertEqual(menu.map(\.identifier), ["en-US", "ru-RU", "pt-BR"])
        XCTAssertEqual(menu.filter(\.isChecked).map(\.identifier), ["pt-BR"])
    }

    /// The review of phase 3, finding 3: the remembered language started the dictation but is no candidate; once tinylid
    /// moves to another language it stays in the menu, so it can be picked back.
    func testMenuListsTheRememberedLanguage() {
        let menu = chatInputDictationLanguageMenu(candidates: ["en-US"], remembered: "uz", picked: nil, heard: "ru", transcribed: ["en", "ru", "uz"])
        XCTAssertEqual(menu.map(\.identifier), ["en-US", "uz", "ru"])
        XCTAssertEqual(menu.filter(\.isChecked).map(\.identifier), ["ru"])
    }

    func testMenuChecksThePickedLanguageUntilItIsHeard() {
        let menu = chatInputDictationLanguageMenu(candidates: ["en-US", "ru-RU"], picked: "ru-RU", heard: nil, transcribed: ["en", "ru"])
        XCTAssertEqual(menu.filter(\.isChecked).map(\.identifier), ["ru-RU"])
        // The same language in another form is one row.
        let same = chatInputDictationLanguageMenu(candidates: ["en-US", "ru"], picked: nil, heard: "ru-RU", transcribed: ["en", "ru"])
        XCTAssertEqual(same.map(\.identifier), ["en-US", "ru"])
        XCTAssertEqual(same.filter(\.isChecked).map(\.identifier), ["ru"])
    }

    func testMenuListsOnlyLanguagesDictationWrites() {
        let menu = chatInputDictationLanguageMenu(candidates: ["en-US", "uz-UZ", "ru-RU"], picked: nil, heard: nil, transcribed: ["en", "ru"])
        XCTAssertEqual(menu.map(\.identifier), ["en-US", "ru-RU"])
        // Not known yet: nothing is left out.
        XCTAssertEqual(chatInputDictationLanguageMenu(candidates: ["en-US", "uz-UZ"], picked: nil, heard: nil, transcribed: []).count, 2)
    }

    // MARK: - Failures

    func testFailureText() {
        func text(_ failure: ChatInputDictationSession.Failure) -> String {
            return chatInputDictationFailureText(failure, speechDenied: "denied", unavailable: "unavailable", generic: "generic")
        }
        XCTAssertEqual(text(.speechDenied), "denied")
        XCTAssertEqual(text(.unavailable), "unavailable")
        XCTAssertEqual(text(.generic), "generic")
    }
}
