import Foundation

/// Whether Apple's SpeechAnalyzer is forced for dictation and message transcription (the user, 2026-11-18, "Force
/// SpeechAnalyzer"): then a language its `DictationTranscriber` serves on the phone goes to it, even where a tinyasr pack
/// writes it. The app reads it in one place, `ChatInputDictationModels.isSpeechAnalyzerForced`. Values only.
public enum SpeechAnalyzerGate {
    /// The app-config flag: a bool, missing = off.
    public static let appConfigKey = "ios_dictation_speech_analyzer"

    /// The debug switch (on forces it, off defers to the server) or the server's flag; never with the dictation's
    /// killswitch present (`ios_killswitch_disable_dictation`, whatever its value), nor without SpeechAnalyzer
    /// (`hasAnalyzer`: iOS 26+).
    public static func isForced(debugFlag: Bool, appConfigValue: Any?, killswitchValue: Any?, hasAnalyzer: Bool) -> Bool {
        guard killswitchValue == nil, hasAnalyzer else {
            return false
        }
        return debugFlag || SpeechAnalyzerGate.readsTrue(appConfigValue)
    }

    /// Who asks iOS for Apple's model (the review of "Force SpeechAnalyzer", I1).
    public enum InstallAsker: Equatable, Sendable {
        /// A dictation: `keeping`, the person's dictation languages (tinylid labels: the remembered one, the app's, the
        /// keyboards', the device's, and the dictation's candidates), whose reservations are never released for it.
        case dictation(keeping: Set<String>)
        /// A voice or video message's transcription: it never costs a reservation, so never releases one, and asks only
        /// when there is room.
        case message
    }

    /// Before `AssetInventory.assetInstallationRequest(supporting:)`, which reserves the locale it needs: whether to make
    /// it. A dictation's always (its request may release one other reservation, `reservationToRelease`); a message's
    /// only when it costs no reservation: `locale` (an identifier) reserved already, or fewer than `maximum` reserved.
    public static func mayRequestInstall(asker: InstallAsker, locale: String, reserved: [String], maximum: Int) -> Bool {
        switch asker {
        case .dictation:
            return true
        case .message:
            return reserved.contains(where: { SpeechAnalyzerGate.isSameLocale($0, locale) }) || reserved.count < maximum
        }
    }

    /// After `assetInstallationRequest(supporting:)` itself threw (not the download): the reserved locale (an identifier,
    /// as `reservedLocales` lists it) to release so the request may go through once more. Only for a dictation, only
    /// when the error is the reservation limit itself (`isReservationLimit`: Speech's `tooManyAssetLocalesAllocated`)
    /// and the reservations read full (`maximum`, `maximumReservedLocales`): the first whose language (a tinylid label)
    /// is neither the one being installed (`installing`, whose reservation the request may just have made) nor one the
    /// person dictates in (`keeping`). Nil otherwise: any other error, a message, or none that may go.
    public static func reservationToRelease(asker: InstallAsker, isReservationLimit: Bool, reserved: [String], maximum: Int, installing: String) -> String? {
        guard case let .dictation(keeping) = asker, isReservationLimit, reserved.count >= maximum else {
            return nil
        }
        return reserved.first(where: { identifier in
            let label = DictationLanguageLabel.label(forIdentifier: identifier)
            return label != installing && !keeping.contains(label)
        })
    }

    /// The reservations an install request made: those in `after` that weren't in `before` (identifiers; "de-DE" and
    /// "de_DE" alike). They are this app's, released when the flag is off (`SpeechAnalyzerReservationRecord`).
    public static func newReservations(before: [String], after: [String]) -> [String] {
        return after.filter { identifier in
            !before.contains(where: { SpeechAnalyzerGate.isSameLocale($0, identifier) })
        }
    }

    /// Two locale identifiers name the same locale: "de-DE", "de_DE" and "DE_de" alike.
    public static func isSameLocale(_ lhs: String, _ rhs: String) -> Bool {
        return SpeechAnalyzerGate.normalized(lhs) == SpeechAnalyzerGate.normalized(rhs)
    }

    static func normalized(_ identifier: String) -> String {
        return identifier.replacingOccurrences(of: "-", with: "_").lowercased()
    }

    /// An app-config value that means on: true, a non-zero number, or "1" / "true".
    static func readsTrue(_ value: Any?) -> Bool {
        switch value {
        case let value as Bool:
            return value
        case let value as NSNumber:
            return value.doubleValue != 0.0
        case let value as String:
            return ["1", "true"].contains(value.lowercased())
        default:
            return false
        }
    }
}

/// The locales this app reserved with AssetInventory for "Force SpeechAnalyzer" (its install requests'
/// `SpeechAnalyzerGate.newReservations`), persisted: a launch with the flag off releases these and only these (the review
/// of "Force SpeechAnalyzer", M4). Main queue.
public final class SpeechAnalyzerReservationRecord {
    public static let defaultKey = "ChatInputDictation.speechAnalyzerReservations"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults, key: String = SpeechAnalyzerReservationRecord.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    /// In the order they were made.
    public var identifiers: [String] {
        return self.defaults.stringArray(forKey: self.key) ?? []
    }

    public func record(_ identifiers: [String]) {
        var current = self.identifiers
        for identifier in identifiers where !current.contains(where: { SpeechAnalyzerGate.isSameLocale($0, identifier) }) {
            current.append(identifier)
        }
        self.defaults.set(current, forKey: self.key)
    }

    /// Released (to make room, or with the flag off).
    public func forget(_ identifier: String) {
        let current = self.identifiers.filter { !SpeechAnalyzerGate.isSameLocale($0, identifier) }
        if current.isEmpty {
            self.defaults.removeObject(forKey: self.key)
        } else {
            self.defaults.set(current, forKey: self.key)
        }
    }
}

/// Why Apple's recognizer in a language didn't run: it failed (no model for it on the device, or its pass failed after
/// it started), or it may run later (not made in `systemMakeTimeout`, a pass that went without progress, or not made for
/// now: the analyzer didn't start, no audio format, `DictationFailure.unavailableNow`; the user, 2026-11-21: "Count as
/// timeouts"), `timedOut`.
public enum SpeechAnalyzerMiss: Equatable {
    case failed
    case timedOut
}

/// Locales whose `assetInstallationRequest(supporting:)` answered nil, nothing to install, counted as installed for the
/// launch where `AssetInventory.status` reads `.supported` (the device finding of the review of "Force SpeechAnalyzer": on
/// macOS 27 the status read `.supported` for an en_US model that transcribed, so `.installed` alone could leave the flag
/// doing nothing). The installed lookups take them as installed locales too (`identifiers(language:)`), since the
/// install picks its locale among the supported ones (the device's region, say) and the lookups otherwise see only the
/// given locale and `installedLocales`. A language whose recognizer or pass then fails or times out loses its marks
/// (`unmark`); after a failure it isn't marked again in the launch (`mark`). Any queue.
public final class SpeechAnalyzerInstallMarks: @unchecked Sendable {
    private let lock = NSLock()
    private var marked: [String] = []
    /// Languages (tinylid labels) whose marks `unmark` let go in this launch for a definite failure: never marked again
    /// in it.
    private var healed: Set<String> = []
    /// Every heal that let something go, by language, in order (`unmarkCount`, `languagesUnmarked(since:)`).
    private var unmarks: [String] = []

    public init() {
    }

    /// How many heals have let marks go so far: a read of the installed languages notes it as it starts.
    public var unmarkCount: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.unmarks.count
    }

    /// The languages whose marks a heal let go after `count` heals and that have none now (not marked again since): a
    /// read that began at `count` saw their marks and leaves them out (deferred minor 1, the review of fix pass 3's
    /// finding 4: otherwise the live card's menu offered a healed language again until the next read).
    public func languagesUnmarked(since count: Int) -> Set<String> {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let since = Set(self.unmarks.dropFirst(max(0, count)))
        return since.filter { language in
            !self.marked.contains(where: { DictationLanguageLabel.label(forIdentifier: $0) == language })
        }
    }

    /// Counts `identifier`'s locale as installed; true when it is marked (now or before). False, marking nothing, when
    /// its language lost its marks in this launch for a definite failure (`unmark` with `.failed`): that heal happens at
    /// most once per language a launch (the review of fix pass 2, I2), so a later "nothing to install" answer doesn't
    /// make every other dictation and message in it pay a failed make again. A timeout's heal doesn't stop it.
    @discardableResult
    public func mark(_ identifier: String) -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.healed.contains(DictationLanguageLabel.label(forIdentifier: identifier)) {
            return false
        }
        if !self.marked.contains(where: { SpeechAnalyzerGate.isSameLocale($0, identifier) }) {
            self.marked.append(identifier)
        }
        return true
    }

    public func contains(_ identifier: String) -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.marked.contains(where: { SpeechAnalyzerGate.isSameLocale($0, identifier) })
    }

    /// The marked locales of `language` (a tinylid label), in the order marked.
    public func identifiers(language: String) -> [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.marked.filter { DictationLanguageLabel.label(forIdentifier: $0) == language }
    }

    /// The mark heals itself (the review of the flag's fix pass, M-b): Apple's recognizer in `language` (a tinylid label)
    /// didn't run (`miss`), so a mark of that language may be wrong. Every marked locale of it goes; returns them, in the
    /// order marked (none: nothing was marked, nothing changes). After a definite failure the language isn't marked again
    /// in the launch (`mark`; the review of fix pass 2, I2). After a timeout it may be: a model that runs can miss a limit
    /// on a cold start, and for a language no pack writes (Polish) a heal that stuck would leave no dictation in it until
    /// the app restarts (the review of fix pass 3, finding 1; the user, 2026-11-21).
    @discardableResult
    public func unmark(language: String, miss: SpeechAnalyzerMiss) -> [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let unmarked = self.marked.filter { DictationLanguageLabel.label(forIdentifier: $0) == language }
        if !unmarked.isEmpty {
            self.marked.removeAll(where: { DictationLanguageLabel.label(forIdentifier: $0) == language })
            self.unmarks.append(language)
            if miss == .failed {
                self.healed.insert(language)
            }
        }
        return unmarked
    }

    /// Every marked locale.
    public var all: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.marked
    }
}
