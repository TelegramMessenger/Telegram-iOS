import Foundation
import XCTest
import TelegramCore
@testable import ChatInputDictation

final class LocalTranscriptionMarkTests: XCTestCase {
    /// The mark that a transcription was made on the device is kept on the message as derived data.
    func testTheMarkIsKeptThroughTheStoredEntry() throws {
        let mark = LocalTranscriptionMark()
        let entry = try XCTUnwrap(EngineCodableEntry(mark))
        XCTAssertEqual(entry.get(LocalTranscriptionMark.self), mark)
        XCTAssertTrue(mark.onDevice)
    }

    /// The guide of 2026-11-24, §8.3: opening a transcription made the other way than the switch says now makes it the
    /// new way, when that way may run (the server's needs Premium, a trial or a boost). Made the same way: as before.
    func testATranscriptionMadeTheOtherWayIsMadeAnewWhenOpened() {
        // The server's text, the device's path on: made anew on the device.
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: false))
        // The device's text, the switch turned off: made anew by the server where it may.
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: false, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: true))
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: false, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: false))
        // Made the way it would be made now: as it is.
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: true))
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: false, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: true))
    }

    /// The review of phase 4, finding 1: whether the server may transcribe shows Premium's tooltip when it may not, so it
    /// is asked only when the new way is the server's (it was asked at every expand, and a free user saw the tooltip).
    func testTheServerIsAskedOnlyWhenTheNewWayIsItsOwn() {
        var asked = 0
        func allowed() -> Bool {
            asked += 1
            return true
        }
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: allowed()))
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: allowed()))
        XCTAssertEqual(asked, 0)
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: false, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: allowed()))
        XCTAssertEqual(asked, 1)
    }

    /// The re-review of the phase 4 fixes, finding 2: the device's path off for a reason other than the switch (the
    /// killswitch, the `speech_to_text` gate, models no longer listed) doesn't make the device's text the server's, nor
    /// ask (a free user saw Premium's offer at every open). Only the switch turned off does.
    func testTheDevicesPathUnavailableKeepsItsText() {
        var asked = 0
        func allowed() -> Bool {
            asked += 1
            return true
        }
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: allowed()))
        XCTAssertEqual(asked, 0)
    }

    /// The review of phase 4, finding 4: a message the device can't take (over the length limit) isn't made anew on it,
    /// and a failure leaves a finished transcription made the other way in place (it replaced the server's text with the
    /// device's reason, and the text then cost a trial to get back). The re-review, finding 5: a remake that failed isn't
    /// tried again at every open (it ran silently each time and never settled).
    func testAFailedRemakeKeepsTheOtherWaysText() {
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: false, failedOnDeviceBefore: false, serverAllowed: true))
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: true, serverAllowed: true))
        XCTAssertFalse(LocalTranscriptionWay.failureReplaces(hasFinishedText: true, madeOnDevice: false))
        XCTAssertTrue(LocalTranscriptionWay.failureReplaces(hasFinishedText: true, madeOnDevice: true))
        XCTAssertTrue(LocalTranscriptionWay.failureReplaces(hasFinishedText: false, madeOnDevice: false))
    }

    /// A remake over a finished text (made the other way, or Debug Settings ▸ "Speech: Re-transcribe Every Time") keeps
    /// that text until its own is final: its first partial replaced the whole text for a moment, which then came back
    /// (the user, 2026-12-03). With no finished text (none yet, a pending one, a failure's) partials show as they come.
    func testARemakeKeepsTheFinishedTextUntilItsOwnIsFinal() {
        XCTAssertFalse(LocalTranscriptionWay.partialReplaces(hasFinishedText: true, showsAsNew: false))
        XCTAssertTrue(LocalTranscriptionWay.partialReplaces(hasFinishedText: false, showsAsNew: false))
    }

    /// Debug Settings ▸ "Speech: Re-transcribe Every Time" times the device's path, so its remake shows as a first
    /// transcription does: its text as it comes. Kept on screen, the old text showed at once and the remake's own landed
    /// unseen (the user, 2026-12-03: "I press the button and see the text in ~50ms tops").
    func testATimedRemakeShowsItsTextAsItComes() {
        XCTAssertTrue(LocalTranscriptionWay.partialReplaces(hasFinishedText: true, showsAsNew: true))
    }

    /// The bubble hides the text stored before a timed remake until the remake's own text replaces it (or the remake ends).
    func testATimedRemakeHidesTheStoredTextUntilItsOwnComes() {
        XCTAssertNil(LocalTranscriptionWay.shownText(stored: "old", hidden: "old"))
        XCTAssertEqual(LocalTranscriptionWay.shownText(stored: "new", hidden: "old"), "new")
        XCTAssertEqual(LocalTranscriptionWay.shownText(stored: "old", hidden: nil as String?), "old")
        XCTAssertNil(LocalTranscriptionWay.shownText(stored: nil as String?, hidden: "old"))
    }

    /// Debug Settings ▸ "Speech: Re-transcribe Every Time" (timing the device's path): every open transcribes the message
    /// anew on the device, whoever made its text and whether a remake failed before, as long as the device's path runs
    /// for it; never the server, and nothing where the device can't.
    func testAForcedRemakeRunsOnTheDeviceAtEveryOpen() {
        // made on the device, the switch on: as it is, unless forced
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, serverAllowed: true))
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: false, forcedOnDevice: true, serverAllowed: true))
        // a remake that failed before: tried again
        XCTAssertTrue(LocalTranscriptionWay.remakes(madeOnDevice: false, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: true, failedOnDeviceBefore: true, forcedOnDevice: true, serverAllowed: true))
        // the device's path off, or a message over the limit: nothing forced, and the server never asked for it
        var asked = 0
        func allowed() -> Bool {
            asked += 1
            return false
        }
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: false, fitsOnDevice: true, failedOnDeviceBefore: false, forcedOnDevice: true, serverAllowed: allowed()))
        XCTAssertFalse(LocalTranscriptionWay.remakes(madeOnDevice: true, switchSaysDevice: true, deviceRuns: true, fitsOnDevice: false, failedOnDeviceBefore: false, forcedOnDevice: true, serverAllowed: allowed()))
        XCTAssertEqual(asked, 0)
    }

    /// The review of phase 4, finding 3: a secret chat's messages are never in the cloud namespace (incoming ones are
    /// `SecretIncoming`, sent ones stay `Local`), and the round video's Transcribe did nothing there.
    func testASecretChatsMessagesCanBeTranscribed() {
        XCTAssertTrue(LocalTranscriptionWay.isTranscribable(messageNamespace: Namespaces.Message.Cloud, isSecretChat: false))
        XCTAssertTrue(LocalTranscriptionWay.isTranscribable(messageNamespace: Namespaces.Message.SecretIncoming, isSecretChat: true))
        XCTAssertTrue(LocalTranscriptionWay.isTranscribable(messageNamespace: Namespaces.Message.Local, isSecretChat: true))
        XCTAssertFalse(LocalTranscriptionWay.isTranscribable(messageNamespace: Namespaces.Message.Local, isSecretChat: false))
    }
}
