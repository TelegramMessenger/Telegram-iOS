import XCTest
import ChatInputDictation

/// Speech to Text's language rows: what they show of a model and what a tap does (the user's design of 2026-11-24, and
/// the review of it).
final class SpeechModelRowStateTests: XCTestCase {
    /// A download another request finished (a dictation, a screen left earlier) while the row was paused: the file is in.
    /// Before, the row stayed "paused" and its tap did nothing until the screen was opened again.
    func testAFinishedFileWinsOverAPause() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: true, isServed: true, download: nil, pause: ("ru", 0.3)), .downloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: true, isServed: true, download: ("ru", 0.9), pause: nil), .downloaded)
    }

    /// An older file of the line serves it (Uzbek's version 2 while version 3 waits for Wi-Fi): it works, and its newer
    /// file is an update the background skipped, which the guide of 2026-11-24 shows as Update (§2.3, §9; before, it
    /// showed as downloaded, and earlier still as "↓ size", where checking it downloaded nothing). A tap on a checked row
    /// fetches it, on any network; an unchecked one checks the language, which fetches the newest too.
    func testAnOlderFileServingShowsAnUpdate() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uz", hasOwnFile: false, isServed: true, download: nil, pause: nil), .updateAvailable)
        // The model works: a tap does what it does on a downloaded row (until the settings phase gives Update its own
        // button; the review of phase 2, finding 4: a checked row couldn't be unchecked without 33 MB). Newly checking
        // the language fetches the newest.
        XCTAssertTrue(SpeechModelRowTap.downloadsAfterSelection(wasChecked: false, isChecked: true, state: .updateAvailable))
        XCTAssertFalse(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: true, state: .updateAvailable))
    }

    /// The newest file downloading over an older one shows its progress.
    func testARunningDownloadShowsItsProgress() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: true, download: ("ru", 0.4), pause: nil), .downloading(0.4))
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: ("ru", 0.4), pause: nil), .downloading(0.4))
    }

    func testAPausedOrMissingModel() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: nil, pause: ("ru", 0.3)), .paused(0.3))
        XCTAssertEqual(SpeechModelRowState.resolve(language: "ru", hasOwnFile: false, isServed: false, download: nil, pause: nil), .notDownloaded)
    }

    /// One model writes several languages (en-ru-uk): only the row tapped shows its download or its pause (the user,
    /// 2026-11-24); the others show what their files say, and turn "Downloaded" when the file is in.
    func testOnlyTheRowThatStartedADownloadShowsIt() {
        XCTAssertEqual(SpeechModelRowState.resolve(language: "en", hasOwnFile: false, isServed: false, download: ("ru", 0.4), pause: nil), .notDownloaded)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uk", hasOwnFile: false, isServed: false, download: nil, pause: ("ru", 0.3)), .notDownloaded)
        // An older file serves it while another row downloads the update: what its files say, an update; its tap
        // unchecks (the download runs already), as a missing model's does.
        XCTAssertEqual(SpeechModelRowState.resolve(language: "uz", hasOwnFile: false, isServed: true, download: ("uz-other", 0.4), pause: nil), .updateAvailable)
        XCTAssertEqual(SpeechModelRowState.resolve(language: "en", hasOwnFile: true, isServed: true, download: nil, pause: nil), .downloaded)
    }

    /// A running download pauses, a paused one of a checked language resumes, a language with variants opens its menu,
    /// anything else checks or unchecks.
    /// The designer's row (2026-11-25), and the user's "the row tap selects" (2026-11-24): a tap on the row checks or
    /// unchecks the language, whatever its model's state.
    func testATapOnTheRowSelects() {
        for state: SpeechModelRowState in [.notDownloaded, .downloading(0.4), .paused(0.3), .downloaded, .updateAvailable] {
            XCTAssertEqual(SpeechModelRowTap.action(target: .row, state: state, hasVariants: true), .toggle, "\(state)")
            XCTAssertEqual(SpeechModelRowTap.action(target: .row, state: state, hasVariants: false), .toggle, "\(state)")
        }
    }

    /// The name, with its up-down chevron where the language has variants, opens their menu; without, it is the row.
    func testATapOnTheNameOpensTheVariants() {
        XCTAssertEqual(SpeechModelRowTap.action(target: .name, state: .downloaded, hasVariants: true), .openVariants)
        XCTAssertEqual(SpeechModelRowTap.action(target: .name, state: .notDownloaded, hasVariants: true), .openVariants)
        XCTAssertEqual(SpeechModelRowTap.action(target: .name, state: .downloaded, hasVariants: false), .toggle)
    }

    /// The model's state under the name (the arrow or the pause sign, and the size): a download starts, resumes or
    /// updates (the guide's Update, §9: a skipped update downloads on any network), a running one pauses; downloaded,
    /// it is the row.
    func testATapOnTheStateDownloadsOrPauses() {
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .notDownloaded, hasVariants: false), .download)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .paused(0.3), hasVariants: true), .download)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .updateAvailable, hasVariants: false), .download)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .downloading(0.4), hasVariants: false), .pause)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .downloaded, hasVariants: false), .toggle)
    }

    /// No download where one can't start: the model downloads from another row already (one model writes several
    /// languages, and only the row tapped shows it: the review of phase 1), or the library gave up on it this launch
    /// (it came bad twice). A running download still pauses.
    func testTheStateDoesNothingWhereNoDownloadCanStart() {
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .notDownloaded, hasVariants: false, modelDownloading: true), SpeechModelRowTap.none)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .notDownloaded, hasVariants: false, downloadGivenUp: true), SpeechModelRowTap.none)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .updateAvailable, hasVariants: false, modelDownloading: true), SpeechModelRowTap.none)
        XCTAssertEqual(SpeechModelRowTap.action(target: .status, state: .downloading(0.3), hasVariants: false, modelDownloading: true), .pause)
    }

    /// A selection that leaves the language checked fetches a model that isn't here: a variant picked for a checked
    /// language whose model was deleted. Unchecked, downloading or downloaded: nothing to fetch.
    func testASelectionLeavingTheLanguageCheckedFetchesItsMissingModel() {
        XCTAssertTrue(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: true, state: .notDownloaded))
        XCTAssertTrue(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: true, state: .paused(0.3)))
        XCTAssertFalse(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: true, state: .downloading(0.2)))
        XCTAssertFalse(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: true, state: .downloaded))
        XCTAssertFalse(SpeechModelRowTap.downloadsAfterSelection(wasChecked: true, isChecked: false, state: .notDownloaded))
        XCTAssertFalse(SpeechModelRowTap.downloadsAfterSelection(wasChecked: false, isChecked: false, state: .paused(0.3)))
    }

    /// The review of phase 1, finding 3: a newly checked language fetches its line's newest file whatever the row shows,
    /// as before the gap's fix. An older file serving the line shows "Downloaded", and checking the language still
    /// downloads the newest (`startDownload` does nothing when the newest is in already).
    func testNewlyCheckingFetchesTheNewestWhateverTheRowShows() {
        XCTAssertTrue(SpeechModelRowTap.downloadsAfterSelection(wasChecked: false, isChecked: true, state: .downloaded))
        XCTAssertTrue(SpeechModelRowTap.downloadsAfterSelection(wasChecked: false, isChecked: true, state: .notDownloaded))
    }



    /// The review of phase 5: what a row offers beside checking it, for its state's button (shown only where it acts:
    /// a button that dimmed and did nothing took the row's tap) and for VoiceOver, whose users activate the row only
    /// (it checks it) and reach the rest as the row's actions.
    func testTheRowsActions() {
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .notDownloaded, hasVariants: true), [.download, .variants])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .paused(0.3), hasVariants: false), [.download])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .downloading(0.3), hasVariants: false), [.pause])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .updateAvailable, hasVariants: true), [.update, .variants])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .downloaded, hasVariants: true), [.variants])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .downloaded, hasVariants: false), [])
        // No download can start: nothing for the state (the tap is the row's).
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .notDownloaded, hasVariants: false, modelDownloading: true), [])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .notDownloaded, hasVariants: true, downloadGivenUp: true), [.variants])
        XCTAssertEqual(SpeechModelRowTap.rowActions(state: .downloading(0.3), hasVariants: false, modelDownloading: true), [.pause])
    }
}
