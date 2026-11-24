import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCallsUI

private final class FakeSessionHandle: GroupCallCaptionsSessionHandle {
    let localeIdentifier: String
    let update: (CaptionsDisplayState) -> Void
    var startCount = 0
    var stopCount = 0

    init(localeIdentifier: String, update: @escaping (CaptionsDisplayState) -> Void) {
        self.localeIdentifier = localeIdentifier
        self.update = update
    }

    func start() {
        self.startCount += 1
    }

    func stop() {
        self.stopCount += 1
    }
}

final class GroupCallCaptionsControllerTests: XCTestCase {
    private var availability = ValuePromise<GroupCallCaptionAvailability>(.available, ignoreRepeated: true)
    private var sessions: [FakeSessionHandle] = []
    private var persisted: [(Bool, String?)] = []
    private var scheduled: [(Double, () -> Void)] = []
    private var defaultLocale: String? = "en-US"
    private var installFails: Set<String> = []
    /// Downloads of these identifiers wait for the test to finish them.
    private var installsHeld: Set<String> = []
    private var heldInstalls: [(identifier: String, progress: (Int) -> Void, completion: (Bool) -> Void)] = []
    private let languages = [CaptionLanguageEntry(identifier: "ru", title: "Russian", isInstalled: true)]
    private var downloadTitle: ((String) -> String)?

    private func makeController(isEnabled: Bool, localeIdentifier: String?) -> GroupCallCaptionsController {
        let environment = GroupCallCaptionsController.Environment(
            availability: self.availability.get(),
            makeSession: { [unowned self] identifier, update in
                let session = FakeSessionHandle(localeIdentifier: identifier, update: update)
                self.sessions.append(session)
                return session
            },
            defaultLocale: { [unowned self] completion in
                completion(self.defaultLocale)
            },
            ensureInstalled: { [unowned self] identifier, progress, completion in
                if self.installsHeld.contains(identifier) {
                    self.heldInstalls.append((identifier, progress, completion))
                } else if self.installFails.contains(identifier) {
                    progress(10)
                    completion(false)
                } else {
                    progress(100)
                    completion(true)
                }
            },
            languages: { [unowned self] completion in
                completion(self.languages)
            },
            languageTitle: { identifier in
                return "title(\(identifier))"
            },
            persist: { [unowned self] enabled, identifier in
                self.persisted.append((enabled, identifier))
            },
            after: { [unowned self] delay, f in
                self.scheduled.append((delay, f))
            },
            log: { _ in },
            downloadTitle: self.downloadTitle
        )
        return GroupCallCaptionsController(environment: environment, isEnabled: isEnabled, localeIdentifier: localeIdentifier, stateUpdated: {})
    }

    private var running: [FakeSessionHandle] {
        return self.sessions.filter { $0.startCount > $0.stopCount }
    }

    func testRunsOnlyWhenEnabledVisibleAndAvailable() {
        let controller = self.makeController(isEnabled: false, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertTrue(self.running.isEmpty)

        controller.setEnabled(true)
        XCTAssertEqual(self.running.count, 1)

        controller.setIsScreenVisible(false)
        XCTAssertTrue(self.running.isEmpty)

        controller.setIsScreenVisible(true)
        XCTAssertEqual(self.running.count, 1)

        self.availability.set(.broadcast)
        XCTAssertTrue(self.running.isEmpty)

        self.availability.set(.available)
        XCTAssertEqual(self.running.count, 1)

        controller.setEnabled(false)
        XCTAssertTrue(self.running.isEmpty)
        XCTAssertEqual(controller.displayState, .hidden)
        XCTAssertEqual(self.persisted.last?.0, false)
    }

    func testUnavailableShowsCopy() {
        self.availability.set(.broadcast)
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(controller.displayState, .status(.unavailable("Captions aren't available when listening to a large voice chat.")))
        XCTAssertTrue(self.running.isEmpty)
    }

    func testRecognizerUnavailableShowsCopy() {
        self.availability.set(.recognizerUnavailable)
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(controller.displayState, .status(.unavailable("Speech recognition isn't available on this device.")))
        XCTAssertTrue(self.sessions.isEmpty)
    }

    func testLanguageTitleComesFromTheEnvironment() {
        let controller = self.makeController(isEnabled: true, localeIdentifier: "auto")
        XCTAssertEqual(controller.languageTitle(for: "auto"), "title(auto)")
    }

    func testLanguagesComeFromTheEnvironment() {
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en")
        var result: [CaptionLanguageEntry]?
        controller.listLanguages({ result = $0 })
        XCTAssertEqual(result, self.languages)
    }

    func testStopsWhileTheAppIsInTheBackground() {
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(self.running.count, 1)

        controller.setIsAppActive(false)
        XCTAssertTrue(self.running.isEmpty)

        controller.setIsAppActive(true)
        XCTAssertEqual(self.running.count, 1)
    }

    func testDownloadFailureKeepsPreviousLocale() {
        self.installFails = ["de-DE"]
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["en-US"])

        controller.setLocale("de-DE")
        XCTAssertEqual(controller.displayState, .status(.downloadFailed(language: "title(de-DE)")))
        XCTAssertEqual(controller.localeIdentifier, "en-US")
        XCTAssertFalse(self.persisted.contains(where: { $0.1 == "de-DE" }))
        XCTAssertTrue(self.running.isEmpty)

        XCTAssertEqual(self.scheduled.map(\.0), [3.0])
        self.scheduled.removeFirst().1()
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["en-US"])
    }

    func testNoLocaleAsksToChoose() {
        self.defaultLocale = nil
        let controller = self.makeController(isEnabled: true, localeIdentifier: nil)
        controller.setIsScreenVisible(true)
        XCTAssertEqual(controller.displayState, .status(.chooseLanguage))
        XCTAssertTrue(self.sessions.isEmpty)
    }

    func testDownloadLinesNameTheDownloadTitle() {
        self.downloadTitle = { _ in "the Nemotron model" }
        self.installsHeld = ["auto"]
        let controller = self.makeController(isEnabled: true, localeIdentifier: "auto")
        controller.setIsScreenVisible(true)
        let install = self.heldInstalls.removeFirst()
        install.progress(34)
        XCTAssertEqual(controller.displayState, .status(.downloading(language: "the Nemotron model", percent: 34)))
        install.completion(false)
        XCTAssertEqual(controller.displayState, .status(.downloadFailed(language: "the Nemotron model")))
    }

    func testDownloadShowsProgressThenSwitches() {
        self.installsHeld = ["de-DE"]
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)

        controller.setLocale("de-DE")
        XCTAssertTrue(self.running.isEmpty)
        let install = self.heldInstalls.removeFirst()
        install.progress(42)
        XCTAssertEqual(controller.displayState, .status(.downloading(language: "title(de-DE)", percent: 42)))

        install.progress(100)
        install.completion(true)
        XCTAssertEqual(controller.localeIdentifier, "de-DE")
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["de-DE"])
        XCTAssertEqual(self.persisted.last?.1, "de-DE")
        XCTAssertEqual(controller.displayState, .hidden)
    }

    func testInstalledModelShowsNoDownloadLine() {
        self.installsHeld = ["en-US"]
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        self.heldInstalls.first?.progress(100)
        XCTAssertEqual(controller.displayState, .hidden)
    }

    func testCurrentLocaleDownloadFailureRetriesWhenShownAgain() {
        self.installFails = ["en-US"]
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(controller.displayState, .status(.downloadFailed(language: "title(en-US)")))
        XCTAssertTrue(self.sessions.isEmpty)
        XCTAssertTrue(self.scheduled.isEmpty)

        self.installFails = []
        controller.setIsScreenVisible(false)
        controller.setIsScreenVisible(true)
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["en-US"])
    }

    /// A model installed but not allocated to the app makes the session ask for a language; picking the same one again
    /// must retry it.
    func testPickingTheSameLanguageAfterNotInstalledRetries() {
        let controller = self.makeController(isEnabled: true, localeIdentifier: "en-US")
        controller.setIsScreenVisible(true)
        XCTAssertEqual(self.running.count, 1)
        self.running[0].update(.status(.chooseLanguage))
        XCTAssertEqual(controller.displayState, .status(.chooseLanguage))

        controller.setLocale("en-US")
        XCTAssertEqual(self.sessions.count, 2)
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["en-US"])
    }

    func testDefaultLocaleIsPersistedAndUsed() {
        let controller = self.makeController(isEnabled: true, localeIdentifier: nil)
        controller.setIsScreenVisible(true)
        XCTAssertEqual(controller.localeIdentifier, "en-US")
        XCTAssertEqual(self.running.map(\.localeIdentifier), ["en-US"])
        XCTAssertEqual(self.persisted.last?.1, "en-US")
    }
}
