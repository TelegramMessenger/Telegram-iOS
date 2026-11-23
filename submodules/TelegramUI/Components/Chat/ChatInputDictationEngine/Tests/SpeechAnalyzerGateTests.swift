import Foundation
import XCTest
import ChatInputDictationEngine

/// "Force SpeechAnalyzer" (the user, 2026-11-18): the server's `ios_dictation_speech_analyzer` (missing = off), the
/// Debug Settings switch forcing it on whatever the server says, the dictation killswitch over both, nothing before
/// iOS 26.
final class SpeechAnalyzerGateTests: XCTestCase {
    private func forced(debug: Bool = false, config: Any? = nil, killswitch: Any? = nil, hasAnalyzer: Bool = true) -> Bool {
        return SpeechAnalyzerGate.isForced(debugFlag: debug, appConfigValue: config, killswitchValue: killswitch, hasAnalyzer: hasAnalyzer)
    }

    func testTheKeyIsTheServers() {
        XCTAssertEqual(SpeechAnalyzerGate.appConfigKey, "ios_dictation_speech_analyzer")
    }

    func testMissingIsOff() {
        XCTAssertFalse(self.forced())
    }

    func testTheServersValue() {
        XCTAssertTrue(self.forced(config: true))
        XCTAssertTrue(self.forced(config: NSNumber(value: 1)))
        XCTAssertTrue(self.forced(config: "true"))
        XCTAssertFalse(self.forced(config: false))
        XCTAssertFalse(self.forced(config: NSNumber(value: 0)))
        XCTAssertFalse(self.forced(config: "no"))
    }

    /// On forces it whatever the server says; off defers to the server.
    func testTheDebugSwitch() {
        XCTAssertTrue(self.forced(debug: true))
        XCTAssertTrue(self.forced(debug: true, config: false))
        XCTAssertTrue(self.forced(debug: false, config: true))
    }

    func testTheKillswitchWinsOverBoth() {
        XCTAssertFalse(self.forced(debug: true, config: true, killswitch: true))
        XCTAssertFalse(self.forced(debug: true, killswitch: NSNumber(value: 0)))
    }

    /// A dictation's install request threw with the reservations full (the reservation limit itself): one of a language
    /// neither being installed nor among the person's dictation languages goes; none, or not full, nothing.
    func testTheReservationToRelease() {
        let dictation = SpeechAnalyzerGate.InstallAsker.dictation(keeping: ["en", "ru"])
        // Full: the first that is neither the language being installed nor one the person dictates in.
        XCTAssertEqual(SpeechAnalyzerGate.reservationToRelease(asker: dictation, isReservationLimit: true, reserved: ["en_US", "fr_FR", "de_DE"], maximum: 3, installing: "pl"), "fr_FR")
        // The language being installed may have just reserved itself: never released for itself.
        XCTAssertEqual(SpeechAnalyzerGate.reservationToRelease(asker: .dictation(keeping: ["en"]), isReservationLimit: true, reserved: ["pl_PL", "en_US", "it_IT"], maximum: 3, installing: "pl"), "it_IT")
        XCTAssertNil(SpeechAnalyzerGate.reservationToRelease(asker: .dictation(keeping: ["en"]), isReservationLimit: true, reserved: ["pl_PL", "en_US"], maximum: 2, installing: "pl"))
        // All of them the person's: nothing goes.
        XCTAssertNil(SpeechAnalyzerGate.reservationToRelease(asker: dictation, isReservationLimit: true, reserved: ["en_US", "ru_RU"], maximum: 2, installing: "de"))
        // Not full as read: nothing to release.
        XCTAssertNil(SpeechAnalyzerGate.reservationToRelease(asker: .dictation(keeping: ["en"]), isReservationLimit: true, reserved: ["fr_FR"], maximum: 3, installing: "de"))
    }

    /// The review of Force SpeechAnalyzer, I1: only the reservation-limit error releases anything, never another error,
    /// even with the reservations full.
    func testOnlyTheReservationLimitReleases() {
        XCTAssertNil(SpeechAnalyzerGate.reservationToRelease(asker: .dictation(keeping: ["en"]), isReservationLimit: false, reserved: ["en_US", "fr_FR", "de_DE"], maximum: 3, installing: "pl"))
    }

    /// I1 and M5: a message's install never releases a reservation, whatever the error, and is asked for only when it
    /// costs none (a free place, or its locale reserved already).
    func testAMessagesInstallNeverReleasesAndNeedsRoom() {
        XCTAssertNil(SpeechAnalyzerGate.reservationToRelease(asker: .message, isReservationLimit: true, reserved: ["fr_FR", "de_DE"], maximum: 2, installing: "ru"))
        XCTAssertTrue(SpeechAnalyzerGate.mayRequestInstall(asker: .message, locale: "ru_RU", reserved: ["fr_FR"], maximum: 2))
        XCTAssertFalse(SpeechAnalyzerGate.mayRequestInstall(asker: .message, locale: "ru_RU", reserved: ["fr_FR", "de_DE"], maximum: 2))
        XCTAssertTrue(SpeechAnalyzerGate.mayRequestInstall(asker: .message, locale: "ru-RU", reserved: ["fr_FR", "ru_RU"], maximum: 2))
        // A dictation asks whatever the room: it may release one the person doesn't dictate in.
        XCTAssertTrue(SpeechAnalyzerGate.mayRequestInstall(asker: .dictation(keeping: []), locale: "ru_RU", reserved: ["fr_FR", "de_DE"], maximum: 2))
    }

    /// M4: the reservations a request made are those it added; they are recorded as this app's (persisted), and
    /// forgotten once released.
    func testOurReservationsAreRecorded() throws {
        XCTAssertEqual(SpeechAnalyzerGate.newReservations(before: ["en_US"], after: ["en-US", "de_DE"]), ["de_DE"])
        XCTAssertEqual(SpeechAnalyzerGate.newReservations(before: ["en_US", "de_DE"], after: ["en_US", "de_DE"]), [])
        let suite = "SpeechAnalyzerGateTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
        }
        let record = SpeechAnalyzerReservationRecord(defaults: defaults)
        XCTAssertEqual(record.identifiers, [])
        record.record(["de_DE", "fr_FR"])
        record.record(["de-DE"])
        XCTAssertEqual(SpeechAnalyzerReservationRecord(defaults: defaults).identifiers, ["de_DE", "fr_FR"])
        record.forget("de-DE")
        XCTAssertEqual(SpeechAnalyzerReservationRecord(defaults: defaults).identifiers, ["fr_FR"])
        record.forget("fr_FR")
        XCTAssertEqual(SpeechAnalyzerReservationRecord(defaults: defaults).identifiers, [])
    }

    /// The device finding: a locale whose install request found nothing to install counts as installed, and the
    /// installed lookups find it by its language even when the install picked another region than the given locale.
    func testANothingToInstallMarkIsFoundByItsLanguage() {
        let marks = SpeechAnalyzerInstallMarks()
        XCTAssertFalse(marks.contains("de_AT"))
        marks.mark("de_AT")
        marks.mark("de-AT")
        XCTAssertTrue(marks.contains("de-AT"))
        XCTAssertFalse(marks.contains("de_DE"))
        XCTAssertEqual(marks.identifiers(language: "de"), ["de_AT"])
        XCTAssertEqual(marks.identifiers(language: "fr"), [])
        XCTAssertEqual(marks.all, ["de_AT"])
    }

    /// M-b (the review of the flag's fix pass): the mark heals itself. Apple's recognizer for a marked language that can't
    /// be made (or isn't in time), or a message pass in it that fails, lets every mark of that language go, and says
    /// which (the app then lets the language go from its asked-for installs, so a later dictation asks iOS again);
    /// nothing for a language with no mark.
    func testANothingToInstallMarkIsLetGoWhenItsModelDoesntRun() {
        let marks = SpeechAnalyzerInstallMarks()
        marks.mark("de_AT")
        marks.mark("fr_FR")
        marks.mark("de-DE")
        XCTAssertEqual(marks.unmark(language: "de", miss: .failed), ["de_AT", "de-DE"])
        XCTAssertFalse(marks.contains("de_AT"))
        XCTAssertFalse(marks.contains("de_DE"))
        XCTAssertEqual(marks.identifiers(language: "de"), [])
        XCTAssertEqual(marks.all, ["fr_FR"])
        XCTAssertEqual(marks.unmark(language: "de", miss: .failed), [])
        XCTAssertEqual(marks.unmark(language: "it", miss: .failed), [])
        XCTAssertTrue(marks.contains("fr_FR"))
    }

    /// The review of fix pass 2, I2: the mark heals at most once per language a launch. Once a language's marks were
    /// let go (its model didn't run), a later "nothing to install" answer for it marks nothing (`mark` says so), so
    /// dictations and messages in it stop paying the failed make; other languages mark as before, and an `unmark` that
    /// let nothing go heals nothing.
    func testAHealedLanguageIsNotMarkedAgainInTheLaunch() {
        let marks = SpeechAnalyzerInstallMarks()
        XCTAssertTrue(marks.mark("de_AT"))
        XCTAssertEqual(marks.unmark(language: "de", miss: .failed), ["de_AT"])
        XCTAssertFalse(marks.mark("de_DE"))
        XCTAssertFalse(marks.mark("de-AT"))
        XCTAssertFalse(marks.contains("de_DE"))
        XCTAssertFalse(marks.contains("de_AT"))
        XCTAssertEqual(marks.identifiers(language: "de"), [])
        XCTAssertEqual(marks.unmark(language: "de", miss: .failed), [])
        XCTAssertTrue(marks.mark("fr_FR"))
        XCTAssertTrue(marks.mark("fr-FR"))
        XCTAssertTrue(marks.contains("fr_FR"))
        XCTAssertEqual(marks.unmark(language: "it", miss: .failed), [])
        XCTAssertTrue(marks.mark("it_IT"))
        XCTAssertEqual(marks.all, ["fr_FR", "it_IT"])
    }

    /// The review of fix pass 3, finding 1 (the user, 2026-11-21: "Accept recommendations"): only a definite failure (the
    /// recognizer couldn't be made, or its pass failed) keeps a language unmarked for the launch. A timeout (not made in
    /// time, a pass without progress) lets its marks go, as any heal does, but a later "nothing to install" answer marks
    /// it again: a model that works can miss a limit on a cold start, and a language no pack writes (Polish) would
    /// otherwise have no dictation until the app restarts. A definite failure after a timeout still sticks.
    func testATimedOutLanguageIsMarkedAgainAtTheNextAnswer() {
        let marks = SpeechAnalyzerInstallMarks()
        XCTAssertTrue(marks.mark("pl_PL"))
        XCTAssertEqual(marks.unmark(language: "pl", miss: .timedOut), ["pl_PL"])
        XCTAssertFalse(marks.contains("pl_PL"))
        XCTAssertTrue(marks.mark("pl_PL"))
        XCTAssertTrue(marks.contains("pl_PL"))
        XCTAssertEqual(marks.unmark(language: "pl", miss: .timedOut), ["pl_PL"])
        XCTAssertTrue(marks.mark("pl-PL"))
        XCTAssertEqual(marks.unmark(language: "pl", miss: .failed), ["pl-PL"])
        XCTAssertFalse(marks.mark("pl_PL"))
        XCTAssertFalse(marks.contains("pl_PL"))
    }

    /// Deferred minor 1 (the review of fix pass 3, finding 4; the user, 2026-11-21: "Do the deferred minors"): a read
    /// of the installed languages that began before a heal saw the mark, so it must leave out what was healed since,
    /// unless it was marked again. The marks count their heals (`unmarkCount`, only those that let something go) and
    /// say which languages lost their marks after a count and still have none.
    func testAReadLeavesOutWhatWasHealedWhileItRan() {
        let marks = SpeechAnalyzerInstallMarks()
        marks.mark("pl_PL")
        marks.mark("de_DE")
        let atStart = marks.unmarkCount
        XCTAssertEqual(marks.unmark(language: "it", miss: .failed), [])
        XCTAssertEqual(marks.unmarkCount, atStart)
        XCTAssertEqual(marks.languagesUnmarked(since: atStart), [])
        XCTAssertEqual(marks.unmark(language: "pl", miss: .timedOut), ["pl_PL"])
        XCTAssertEqual(marks.unmark(language: "de", miss: .failed), ["de_DE"])
        XCTAssertEqual(marks.unmarkCount, atStart + 2)
        XCTAssertEqual(marks.languagesUnmarked(since: atStart), ["pl", "de"])
        XCTAssertEqual(marks.languagesUnmarked(since: atStart + 1), ["de"])
        // Marked again after a timeout's heal: installed again, not left out.
        XCTAssertTrue(marks.mark("pl_PL"))
        XCTAssertEqual(marks.languagesUnmarked(since: atStart), ["de"])
    }

    /// Below iOS 26 the flag does nothing.
    func testNothingWithoutTheAnalyzer() {
        XCTAssertFalse(self.forced(debug: true, config: true, hasAnalyzer: false))
    }
}
