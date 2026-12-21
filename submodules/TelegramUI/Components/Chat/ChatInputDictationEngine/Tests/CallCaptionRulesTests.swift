import XCTest
@testable import ChatInputDictationEngine

/// Live captions in group calls (the speech guide's §8.4): when a speaker counts as speaking, when tinylid hears them,
/// and how their language moves.
final class CallCaptionRulesTests: XCTestCase {
    func testSpeechOpensAtMinus38Decibels() {
        let loud = TestResources.scaled(TestResources.whiteNoise(count: 960), toDecibels: -30.0)
        let quiet = TestResources.scaled(TestResources.whiteNoise(count: 960), toDecibels: -45.0)
        XCTAssertTrue(CallCaptionGate.isSpeech(loud))
        XCTAssertFalse(CallCaptionGate.isSpeech(quiet))
        XCTAssertFalse(CallCaptionGate.isSpeech([]))
    }

    func testTheGatesNumbersAreTheGuides() {
        XCTAssertEqual(CallCaptionGate.openRMS, 400.0 / 32768.0, accuracy: 1e-9)
        XCTAssertEqual(CallCaptionGate.preRollSeconds, 0.5)
        XCTAssertEqual(CallCaptionGate.closeAfterSilenceSeconds, 6.0)
        XCTAssertEqual(CallCaptionGate.maximumSessions, 4)
        XCTAssertEqual(CallCaptionSentence.endOfTurnProbability, 0.5)
        XCTAssertEqual(CallCaptionSentence.pauseSeconds, 1.6)
        XCTAssertEqual(CallCaptionSentence.maximumCharacters, 180)
    }

    func testTinyLIDHearsAt1_2_5_10And20SecondsOfSpeech() {
        var schedule = CallCaptionIdentificationSchedule()
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 0.9, audioSeconds: 1.0))
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 1.0, audioSeconds: 1.2))
        schedule.noteVerdict(isSure: true)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 1.5, audioSeconds: 1.7))
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 2.0, audioSeconds: 2.2))
        schedule.noteVerdict(isSure: true)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 4.9, audioSeconds: 5.5))
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 5.0, audioSeconds: 5.6))
        schedule.noteVerdict(isSure: true)
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 10.0, audioSeconds: 11.0))
        schedule.noteVerdict(isSure: true)
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 20.0, audioSeconds: 22.0))
        schedule.noteVerdict(isSure: true)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 40.0, audioSeconds: 44.0))
    }

    func testAnUnsureVerdictIsCheckedAgainAfterHalfASecondMore() {
        var schedule = CallCaptionIdentificationSchedule()
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 2.0, audioSeconds: 2.0))
        schedule.noteVerdict(isSure: false)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 2.3, audioSeconds: 2.4))
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 2.5, audioSeconds: 2.5))
        schedule.noteVerdict(isSure: false)
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 3.0, audioSeconds: 3.0))
        schedule.noteVerdict(isSure: true)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 3.5, audioSeconds: 3.5))
    }

    func testTinyLIDStopsAfter60SecondsOfAudioShortOf20OfSpeech() {
        var schedule = CallCaptionIdentificationSchedule()
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 1.0, audioSeconds: 1.0))
        schedule.noteVerdict(isSure: false)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 19.0, audioSeconds: 60.0))
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 25.0, audioSeconds: 70.0))
    }

    /// tinylid hears the speech alone, so a recheck in a pause would hear what it heard: it waits for more speech.
    func testAnUnsureVerdictIsNotCheckedAgainOnTheSameSpeech() {
        var schedule = CallCaptionIdentificationSchedule()
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 2.0, audioSeconds: 2.0))
        schedule.noteVerdict(isSure: false)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 2.0, audioSeconds: 2.5))
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 2.0, audioSeconds: 4.0))
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 2.1, audioSeconds: 4.1))
    }

    /// Android keeps at most 60 s of a speech's audio for tinylid: no check after it, sure or not, past 20 s of speech too.
    func testTinyLIDStopsAfter60SecondsOfAudioWhateverTheSpeech() {
        var schedule = CallCaptionIdentificationSchedule()
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 20.0, audioSeconds: 22.0))
        schedule.noteVerdict(isSure: false)
        XCTAssertTrue(schedule.shouldIdentify(speechSeconds: 21.0, audioSeconds: 23.0))
        schedule.noteVerdict(isSure: false)
        XCTAssertFalse(schedule.isDone)
        XCTAssertFalse(schedule.shouldIdentify(speechSeconds: 50.0, audioSeconds: 60.0))
        XCTAssertTrue(schedule.isDone)
    }

    func testARivalTakesOverAfterAQuarterOfTheRating() {
        var rating = CallCaptionLanguageRating(language: "ru")
        XCTAssertNil(rating.noteSure("ru", speechMilliseconds: 40000))
        XCTAssertNil(rating.noteSure("uk", speechMilliseconds: 5000))
        XCTAssertEqual(rating.noteSure("uk", speechMilliseconds: 2500), "uk")
        XCTAssertEqual(rating.language, "uk")
        // ru is the rival now, against uk's 7500: a quarter is 1875.
        XCTAssertNil(rating.noteSure("ru", speechMilliseconds: 1000))
        XCTAssertEqual(rating.language, "uk")
    }

    func testASureVerdictForTheCurrentLanguageResetsTheRival() {
        var rating = CallCaptionLanguageRating(language: "ru")
        XCTAssertNil(rating.noteSure("ru", speechMilliseconds: 30000))
        XCTAssertNil(rating.noteSure("uk", speechMilliseconds: 5000))
        XCTAssertNil(rating.noteSure("ru", speechMilliseconds: 1000))
        XCTAssertNil(rating.noteSure("uk", speechMilliseconds: 2500))
        XCTAssertEqual(rating.language, "ru")
    }

    /// A language from before (an earlier session or call) counts as 6 s of their speech: a rival needs 1.5 s of sure
    /// speech, so one misheard first second doesn't move them.
    func testARememberedLanguageCountsAsSixSecondsOfSpeech() {
        XCTAssertEqual(CallCaptionLanguageRating.rememberedMilliseconds, 6000)
        var rating = CallCaptionLanguageRating(language: "ru", milliseconds: CallCaptionLanguageRating.rememberedMilliseconds)
        XCTAssertNil(rating.noteSure("uk", speechMilliseconds: 1000))
        XCTAssertEqual(rating.noteSure("uk", speechMilliseconds: 500), "uk")
    }

    func testTheFirstSureLanguageOfASpeakerWithoutOneIsTheirs() {
        var rating = CallCaptionLanguageRating(language: nil)
        XCTAssertEqual(rating.noteSure("de", speechMilliseconds: 1000), "de")
        XCTAssertEqual(rating.language, "de")
    }

    // MARK: - Sentence ends (Android's `DictationAsr.Stream.handle`, `LiveCaptions.Speaker`)

    private static func text(_ finalized: String, _ volatile: String) -> DictationTranscript {
        return DictationTranscript(finalized: finalized, volatile: volatile)
    }

    func testAnEndOfTurnWithNoOpenWordEndsTheSentence() {
        var sentence = CallCaptionSentenceEnd()
        XCTAssertTrue(sentence.noteText(CallCaptionRulesTests.text("See you.", ""), endOfTurn: true))
    }

    func testAnEndOfTurnWhileWordsAreOpenWaitsForThem() {
        var sentence = CallCaptionSentenceEnd()
        XCTAssertFalse(sentence.noteText(CallCaptionRulesTests.text("See", " you"), endOfTurn: true))
        XCTAssertTrue(sentence.isEndOfTurnPending)
        // Words heard meanwhile join the sentence; it ends at the first text with none open.
        XCTAssertFalse(sentence.noteText(CallCaptionRulesTests.text("See you", " there"), endOfTurn: false))
        XCTAssertTrue(sentence.noteText(CallCaptionRulesTests.text("See you there.", ""), endOfTurn: false))
        XCTAssertFalse(sentence.isEndOfTurnPending)
    }

    func testAnEndOfTurnWithNothingSaidEndsNothing() {
        var sentence = CallCaptionSentenceEnd()
        XCTAssertFalse(sentence.noteText(CallCaptionRulesTests.text("", ""), endOfTurn: true))
        XCTAssertFalse(sentence.isEndOfTurnPending)
    }

    func testAPauseEndsTheSentenceOnlyWhenNoWordIsOpen() {
        var sentence = CallCaptionSentenceEnd()
        XCTAssertFalse(sentence.pauseEnds(quiet: 5.0))
        _ = sentence.noteText(CallCaptionRulesTests.text("See", " you"), endOfTurn: false)
        XCTAssertFalse(sentence.pauseEnds(quiet: 5.0))
        _ = sentence.noteText(CallCaptionRulesTests.text("See you", ""), endOfTurn: false)
        XCTAssertFalse(sentence.pauseEnds(quiet: 1.6))
        XCTAssertTrue(sentence.pauseEnds(quiet: 1.65))
    }

    func testALongSentenceEndsWholeOnceNoWordIsOpen() {
        let words = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        var sentence = CallCaptionSentenceEnd()
        XCTAssertFalse(sentence.noteText(CallCaptionRulesTests.text(words, " more"), endOfTurn: false))
        XCTAssertTrue(sentence.noteText(CallCaptionRulesTests.text(words + " more", ""), endOfTurn: false))
        var atTheLimit = CallCaptionSentenceEnd()
        XCTAssertFalse(atTheLimit.noteText(CallCaptionRulesTests.text(String(repeating: "a", count: 180), ""), endOfTurn: false))
        XCTAssertTrue(atTheLimit.noteText(CallCaptionRulesTests.text(String(repeating: "a", count: 181), ""), endOfTurn: false))
    }
}
