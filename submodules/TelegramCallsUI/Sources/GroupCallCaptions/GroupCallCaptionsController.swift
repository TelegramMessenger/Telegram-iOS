import Foundation
import SwiftSignalKit

/// A running captions session, as the controller sees it.
protocol GroupCallCaptionsSessionHandle: AnyObject {
    func start()
    func stop()
}

/// Decides when the captions session of one group call runs and what the caption area shows: on when enabled, the
/// call screen is visible, the app is active, the call can be tapped and the language is installed; a status line
/// otherwise. Main queue only; every `Environment` callback is expected there too. The recogniser is the
/// `Environment`'s: this controller and the caption area know none.
final class GroupCallCaptionsController {
    struct Environment {
        var availability: Signal<GroupCallCaptionAvailability, NoError>
        var makeSession: (_ localeIdentifier: String, _ update: @escaping (CaptionsDisplayState) -> Void) -> GroupCallCaptionsSessionHandle?
        /// The supported locale closest to the app's language, or nil.
        var defaultLocale: (_ completion: @escaping (String?) -> Void) -> Void
        /// Downloads the language model if needed; `progress` gets 0–100, `completion` whether it is installed.
        var ensureInstalled: (_ identifier: String, _ progress: @escaping (Int) -> Void, _ completion: @escaping (Bool) -> Void) -> Void
        /// The languages the recogniser offers, for the menu.
        var languages: (_ completion: @escaping ([CaptionLanguageEntry]) -> Void) -> Void
        var languageTitle: (_ identifier: String) -> String
        var persist: (_ enabled: Bool, _ localeIdentifier: String?) -> Void
        var after: (_ delay: Double, _ f: @escaping () -> Void) -> Void
        var log: (String) -> Void
        /// What the download and download-failure lines name while `identifier` installs; the language's title when
        /// nil. Nemotron downloads one model for every language.
        var downloadTitle: ((_ identifier: String) -> String)? = nil
    }

    /// How long a failed language switch shows its error before the previous language resumes.
    static let downloadFailedDuration: Double = 3.0

    private let environment: Environment
    private let stateUpdated: () -> Void
    private var availabilityDisposable: Disposable?

    private(set) var displayState: CaptionsDisplayState = .hidden
    private(set) var isEnabled: Bool
    private(set) var localeIdentifier: String?

    private var isScreenVisible = false
    /// The app is in the foreground: a locked phone or a backgrounded app keeps the call screen "visible".
    private var isAppActive = true
    private var availability: GroupCallCaptionAvailability?

    private var isResolvingDefaultLocale = false
    private var hasNoDefaultLocale = false

    private var installedLocales = Set<String>()
    /// A download in flight: the current locale's, or a switch to another one.
    private var installingLocale: String?
    private var installToken = 0
    /// The current locale's download failed; retried when captions are re-enabled or the screen is shown again.
    private var failedLocale: String?
    /// A failed switch: shown for `downloadFailedDuration`, then the previous locale resumes.
    private var switchFailure: (token: Int, language: String)?
    private var downloadPercent: Int?

    private var session: GroupCallCaptionsSessionHandle?
    private var sessionLocale: String?
    private var sessionToken = 0
    private var sessionState: CaptionsDisplayState = .hidden

    private var isRefreshing = false
    private var needsRefresh = false
    private var isInitializing = true

    init(environment: Environment, isEnabled: Bool, localeIdentifier: String?, stateUpdated: @escaping () -> Void) {
        self.environment = environment
        self.isEnabled = isEnabled
        self.localeIdentifier = localeIdentifier
        self.stateUpdated = stateUpdated

        self.availabilityDisposable = environment.availability.start(next: { [weak self] value in
            guard let self else {
                return
            }
            self.availability = value
            self.refresh()
        })
        self.isInitializing = false
    }

    deinit {
        self.availabilityDisposable?.dispose()
        self.session?.stop()
    }

    func setEnabled(_ value: Bool) {
        if self.isEnabled == value {
            return
        }
        self.isEnabled = value
        if value {
            self.failedLocale = nil
        }
        self.environment.persist(value, self.localeIdentifier)
        self.refresh()
    }

    func setIsScreenVisible(_ value: Bool) {
        if self.isScreenVisible == value {
            return
        }
        self.isScreenVisible = value
        if value {
            self.failedLocale = nil
        }
        self.refresh()
    }

    func setIsAppActive(_ value: Bool) {
        if self.isAppActive == value {
            return
        }
        self.isAppActive = value
        self.refresh()
    }

    /// Switches to `identifier`, downloading its model first; on failure the previous locale stays.
    func setLocale(_ identifier: String) {
        // The session asks for a language when its model turned out not to be usable: picking it again retries.
        let sessionNeedsLanguage = self.session != nil && self.sessionState == .status(.chooseLanguage)
        if identifier == self.localeIdentifier && self.installingLocale == nil && self.failedLocale != identifier && !sessionNeedsLanguage {
            return
        }
        self.failedLocale = nil
        self.switchFailure = nil
        self.hasNoDefaultLocale = false
        if sessionNeedsLanguage {
            self.stopSession()
        }
        self.install(identifier, isSwitch: true)
        self.refresh()
    }

    func listLanguages(_ completion: @escaping ([CaptionLanguageEntry]) -> Void) {
        self.environment.languages(completion)
    }

    func languageTitle(for identifier: String) -> String {
        return self.environment.languageTitle(identifier)
    }

    private func downloadTitle(_ identifier: String) -> String {
        return self.environment.downloadTitle?(identifier) ?? self.environment.languageTitle(identifier)
    }

    // MARK: - State

    private var shouldRun: Bool {
        return self.isEnabled && self.isScreenVisible && self.isAppActive && self.availability == .available
    }

    private func refresh() {
        if self.isRefreshing {
            self.needsRefresh = true
            return
        }
        self.isRefreshing = true
        repeat {
            self.needsRefresh = false
            self.refreshOnce()
        } while self.needsRefresh
        self.isRefreshing = false
        self.updateDisplayState()
    }

    private func refreshOnce() {
        if self.shouldRun && self.localeIdentifier == nil && !self.isResolvingDefaultLocale && !self.hasNoDefaultLocale && self.installingLocale == nil {
            self.isResolvingDefaultLocale = true
            self.environment.defaultLocale({ [weak self] identifier in
                guard let self else {
                    return
                }
                self.isResolvingDefaultLocale = false
                if self.localeIdentifier == nil && self.installingLocale == nil {
                    if let identifier {
                        self.localeIdentifier = identifier
                        self.environment.persist(self.isEnabled, identifier)
                    } else {
                        self.hasNoDefaultLocale = true
                    }
                }
                self.refresh()
            })
        }

        if self.shouldRun, let locale = self.localeIdentifier, self.installingLocale == nil, self.failedLocale != locale, !self.installedLocales.contains(locale) {
            self.install(locale, isSwitch: false)
        }

        var runLocale: String?
        if self.shouldRun, let locale = self.localeIdentifier, self.installedLocales.contains(locale), self.installingLocale == nil, self.switchFailure == nil {
            runLocale = locale
        }
        if self.sessionLocale != runLocale {
            self.stopSession()
            if let runLocale {
                self.startSession(locale: runLocale)
            }
        }
    }

    private func install(_ identifier: String, isSwitch: Bool) {
        self.installToken += 1
        let token = self.installToken
        self.installingLocale = identifier
        self.downloadPercent = nil
        let startedAt = CFAbsoluteTimeGetCurrent()
        self.environment.log("captions: download language=\(identifier) start")
        self.environment.ensureInstalled(identifier, { [weak self] percent in
            guard let self, self.installToken == token, self.installingLocale == identifier else {
                return
            }
            // An installed model reports 100 at once: no status line for it.
            if percent < 100 && self.downloadPercent != percent {
                self.downloadPercent = percent
                self.updateDisplayState()
            }
        }, { [weak self] success in
            guard let self, self.installToken == token, self.installingLocale == identifier else {
                return
            }
            let ms = Int((CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0)
            self.environment.log("captions: download language=\(identifier) result=\(success ? "ok" : "failed") ms=\(ms)")
            self.installingLocale = nil
            self.downloadPercent = nil
            if success {
                self.installedLocales.insert(identifier)
                if self.localeIdentifier != identifier {
                    self.localeIdentifier = identifier
                    self.environment.persist(self.isEnabled, identifier)
                }
            } else if isSwitch && self.localeIdentifier != nil && self.localeIdentifier != identifier {
                self.switchFailure = (token, self.downloadTitle(identifier))
                self.environment.after(GroupCallCaptionsController.downloadFailedDuration, { [weak self] in
                    guard let self, let switchFailure = self.switchFailure, switchFailure.token == token else {
                        return
                    }
                    self.switchFailure = nil
                    self.refresh()
                })
            } else {
                // Nothing to fall back to: this becomes the current locale, shown as failed until retried.
                self.localeIdentifier = identifier
                self.failedLocale = identifier
            }
            self.refresh()
        })
    }

    private func startSession(locale: String) {
        self.sessionToken += 1
        let token = self.sessionToken
        guard let session = self.environment.makeSession(locale, { [weak self] state in
            guard let self, self.sessionToken == token else {
                return
            }
            self.sessionState = state
            self.updateDisplayState()
        }) else {
            return
        }
        self.session = session
        self.sessionLocale = locale
        session.start()
    }

    private func stopSession() {
        self.sessionToken += 1
        if let session = self.session {
            session.stop()
        }
        self.session = nil
        self.sessionLocale = nil
        self.sessionState = .hidden
    }

    private func computeDisplayState() -> CaptionsDisplayState {
        if !self.isEnabled {
            return .hidden
        }
        guard let availability = self.availability else {
            return .hidden
        }
        if let copy = GroupCallCaptionsController.unavailableCopy(availability) {
            return .status(.unavailable(copy))
        }
        if let installingLocale = self.installingLocale, let percent = self.downloadPercent {
            return .status(.downloading(language: self.downloadTitle(installingLocale), percent: percent))
        }
        if let switchFailure = self.switchFailure {
            return .status(.downloadFailed(language: switchFailure.language))
        }
        guard let locale = self.localeIdentifier else {
            return self.hasNoDefaultLocale ? .status(.chooseLanguage) : .hidden
        }
        if self.failedLocale == locale {
            return .status(.downloadFailed(language: self.downloadTitle(locale)))
        }
        if self.session == nil {
            return .hidden
        }
        return self.sessionState
    }

    private func updateDisplayState() {
        let state = self.computeDisplayState()
        if state != self.displayState {
            self.displayState = state
            if !self.isInitializing {
                self.stateUpdated()
            }
        }
    }

    static func unavailableCopy(_ availability: GroupCallCaptionAvailability) -> String? {
        switch availability {
        case .available:
            return nil
        case .startsNextCall:
            return "Captions start from the next call."
        case .referenceEngine:
            return "Captions aren't available on the reference engine."
        case .broadcast:
            return "Captions aren't available when listening to a large voice chat."
        case .unsupportedSystem:
            return "Captions need iOS 26."
        case .recognizerUnavailable:
            return "Speech recognition isn't available on this device."
        }
    }
}
