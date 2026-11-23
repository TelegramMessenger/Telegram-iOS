import Foundation
import AVFoundation
import Speech
import ChatInputDictationEngine

/// Apple's SpeechAnalyzer when it is forced (`ChatInputDictationModels.isSpeechAnalyzerForced`, iOS 26+): which languages
/// its `DictationTranscriber` serves on this phone, asking iOS to install a language's model, and transcribing a whole
/// capture or message with it. Every SpeechAnalyzer path (the live recognizer, the stop's pass, messages, the status
/// check and the install) uses the same transcriber configuration (`AnalyzerRecognizer.transcriber(locale:)`), so
/// "installed" means the same thing everywhere. Main queue unless said.
public enum ChatInputDictationSpeechAnalyzer {
    /// `DictationTranscriber.supportedLocales` as last read: what the synchronous reads take (whether dictation is
    /// offered, its candidates, the live card's language menu: `ChatInputDictationLanguages.transcribedLanguages
    /// (speechAnalyzer:)`). Empty until the first read ends: then those reads answer as with the flag off (the packs'
    /// languages). `warm()` reads it; a dictation's start reads it again.
    public private(set) static var supportedIdentifiers: [String] = []
    private static var warmedAt: CFAbsoluteTime?
    private static var isWarming = false
    /// Read again after this long (seconds): iOS may add locales with an update.
    private static let warmInterval: Double = 600.0

    /// Reads the supported locales unless a read is running or ended less than `warmInterval` ago. Asks for nothing.
    public static func warm() {
        guard #available(iOS 26.0, *) else {
            return
        }
        if ChatInputDictationSpeechAnalyzer.isWarming {
            return
        }
        if let warmedAt = ChatInputDictationSpeechAnalyzer.warmedAt, CFAbsoluteTimeGetCurrent() - warmedAt < ChatInputDictationSpeechAnalyzer.warmInterval {
            return
        }
        ChatInputDictationSpeechAnalyzer.isWarming = true
        Task {
            let locales = await DictationTranscriber.supportedLocales
            DispatchQueue.main.async {
                ChatInputDictationSpeechAnalyzer.isWarming = false
                ChatInputDictationSpeechAnalyzer.setSupported(locales)
            }
        }
    }

    private static func setSupported(_ locales: [Locale]) {
        ChatInputDictationSpeechAnalyzer.warmedAt = CFAbsoluteTimeGetCurrent()
        ChatInputDictationSpeechAnalyzer.supportedIdentifiers = locales.map(\.identifier).sorted()
    }

    /// The languages (tinylid labels) whose Apple model was installed at the last read (`languages(candidates:)`, each
    /// dictation's start with the flag): the live card's language menu lists a language only Apple writes only then (the
    /// review of "Force SpeechAnalyzer", M3: a language picked there has no tinylid, so one not installed couldn't be
    /// written). Empty before the first read; a language whose "nothing to install" mark healed leaves it at once
    /// (`nothingToInstallFailed`). Set in this module only (its tests too). Main queue.
    public internal(set) static var installedLanguages: Set<String> = []

    /// How long a dictation's start waits for what SpeechAnalyzer serves (seconds) before it runs as with the flag off
    /// (the review of "Force SpeechAnalyzer", I3).
    public static let readTimeout: Double = 2.0

    /// Locales whose `assetInstallationRequest(supporting:)` answered nil, nothing to install (for the launch): counted
    /// as installed where `AssetInventory.status` reads `.supported` (the device finding: on macOS 27 it read `.supported`
    /// for an en_US model that transcribed, so "installed" alone would leave the flag doing nothing), and looked up as
    /// installed locales of their language (`languages(candidates:)`, `AnalyzerRecognizer.standInLocale`). Any queue (the
    /// marks lock themselves); replaced only by tests, which give each test its own.
    static var installMarks = SpeechAnalyzerInstallMarks()

    /// Whether a locale's model counts as installed: `.installed`, or `.supported` for a locale whose install request
    /// found nothing to install. Any queue.
    @available(iOS 26.0, *)
    static func isInstalled(_ status: AssetInventory.Status, locale: Locale) -> Bool {
        if status == .installed {
            return true
        }
        return status == .supported && ChatInputDictationSpeechAnalyzer.installMarks.contains(locale.identifier)
    }

    /// Counts `locale` as installed (a "nothing to install" answer); false, nothing counted, for a language whose mark
    /// healed for a definite failure in this launch (`SpeechAnalyzerInstallMarks.mark`, the review of fix pass 2, I2).
    /// Any queue.
    @discardableResult
    static func markInstalled(_ locale: Locale) -> Bool {
        return ChatInputDictationSpeechAnalyzer.installMarks.mark(locale.identifier)
    }

    /// The "nothing to install" mark heals itself (the review of the flag's fix pass, M-b): Apple's recognizer in
    /// `language` (a tinylid label) wasn't made, or not in time (a dictation's system route: the coordinator's
    /// `speechAnalyzerNotMade`), or a pass in it (a message's, the stop's) failed or went without progress having written
    /// nothing (`missAfterNoProgress`). When the
    /// language counted as installed only through a mark, the mark was wrong (its model doesn't run): every mark of the
    /// language goes, so does its asked-for install (`requestedInstalls`), so a later dictation asks iOS again, and so
    /// does its place among `installedLanguages`, so the live card's menu stops offering it (the review of fix pass 2,
    /// M3). After a definite failure (`miss` `.failed`: no model for it on the device, its pass failed after it started)
    /// at most once per language a launch: a later "nothing to install" answer marks nothing (I2). After a timeout (not
    /// made in time or for now: the analyzer didn't start, no audio format, its model downloading; a pass without
    /// progress) the next answer counts it again: a model that runs can miss a limit or a start on a cold start, and a
    /// language no pack writes would otherwise have no dictation until the app restarts (the review of fix pass 3,
    /// finding 1; the user, 2026-11-21: "Count as timeouts"). Nothing for a language with no mark (its model reads installed, or isn't). Main queue.
    static func nothingToInstallFailed(language: String, why: String, miss: SpeechAnalyzerMiss) {
        let unmarked = ChatInputDictationSpeechAnalyzer.installMarks.unmark(language: language, miss: miss)
        guard !unmarked.isEmpty else {
            return
        }
        ChatInputDictationSpeechAnalyzer.requestedInstalls.remove(language)
        ChatInputDictationSpeechAnalyzer.installedLanguages.remove(language)
        switch miss {
        case .failed:
            dictationLog("SpeechAnalyzer \(language): \(why), counted as installed only for nothing to install (\(unmarked)): not any more, nor again in this launch; a later dictation asks iOS again")
        case .timedOut:
            dictationLog("SpeechAnalyzer \(language): \(why), counted as installed only for nothing to install (\(unmarked)): not any more; a later dictation asks iOS again, and another such answer counts it again")
        }
    }

    /// What a read of the installed languages lands with: what it found, less a language a heal let go while it ran
    /// (it saw the mark) that hasn't been marked again (deferred minor 1; the review of fix pass 3, finding 4: the menu
    /// offered it again until the next read). `healsBeforeRead`: `installMarks.unmarkCount` as the read began. Any queue.
    static func installedAfterRead(_ found: Set<String>, healsBeforeRead: Int) -> Set<String> {
        return found.subtracting(ChatInputDictationSpeechAnalyzer.installMarks.languagesUnmarked(since: healsBeforeRead))
    }

    /// A pass that went its no-progress limit without progress: its model may not run (`.timedOut`, healing its mark),
    /// unless it had written words before it stalled: then it ran (Apple's answer to the finish sometimes never comes
    /// after silence), and its mark stays (deferred minor 2; the review of fix pass 3, finding 5).
    static func missAfterNoProgress(wroteSomething: Bool) -> SpeechAnalyzerMiss? {
        return wroteSomething ? nil : .timedOut
    }

    /// The reservations this app made for the flag (persisted; the review's M4). Main queue.
    private static let reservationRecord = SpeechAnalyzerReservationRecord(defaults: UserDefaults.standard)

    /// The flag off (read at launch): the reservations this app made for it are released, and only those
    /// (`SpeechAnalyzerReservationRecord`); the system removes their models later. Main queue.
    public static func releaseOurReservations() {
        guard #available(iOS 26.0, *) else {
            return
        }
        let identifiers = ChatInputDictationSpeechAnalyzer.reservationRecord.identifiers
        guard !identifiers.isEmpty else {
            return
        }
        Task {
            for identifier in identifiers {
                let released = await AssetInventory.release(reservedLocale: Locale(identifier: identifier))
                dictationLog("SpeechAnalyzer: flag off, our reservation of \(identifier) released (\(released))")
                DispatchQueue.main.async {
                    ChatInputDictationSpeechAnalyzer.reservationRecord.forget(identifier)
                }
            }
        }
    }

    /// The languages (tinylid labels) SpeechAnalyzer supports, and those whose Apple model is installed, read now for a
    /// dictation or a message (one dictation keeps them: Apple's model landing mid-way switches nothing). Installed is
    /// what the recognizer is made with (`AnalyzerRecognizer.standInLocale` choosing a locale, its model installed by
    /// `isInstalled`), checked for the `candidates` SpeechAnalyzer supports and the languages of
    /// `DictationTranscriber.installedLocales`. Any queue; refreshes `supportedIdentifiers` and `installedLanguages`.
    @available(iOS 26.0, *)
    static func languages(candidates: [(label: String, locale: Locale)]) async -> (languages: SpeechAnalyzerLanguages, installedLocales: [String: Locale]) {
        let supportedLocales = await DictationTranscriber.supportedLocales
        DispatchQueue.main.async {
            ChatInputDictationSpeechAnalyzer.setSupported(supportedLocales)
        }
        let supported = Set(supportedLocales.map { DictationLanguageLabel.label(forIdentifier: $0.identifier) })
        // Heals while this read runs leave their languages out of what it lands with (`installedAfterRead`).
        let healsBeforeRead = ChatInputDictationSpeechAnalyzer.installMarks.unmarkCount
        var toCheck: [(label: String, locale: Locale)] = candidates.filter { supported.contains($0.label) }
        // The locales a request found nothing to install for, of languages outside the candidates too (a sure one).
        let marked = ChatInputDictationSpeechAnalyzer.installMarks.all.map { Locale(identifier: $0) }
        for locale in await DictationTranscriber.installedLocales + marked {
            let label = DictationLanguageLabel.label(forIdentifier: locale.identifier)
            if !toCheck.contains(where: { $0.label == label }) {
                toCheck.append((label, locale))
            }
        }
        var installed: [String: Locale] = [:]
        for item in toCheck {
            if case let .chosen(locale, _) = await AnalyzerRecognizer.standInLocale(language: item.label, locale: item.locale) {
                installed[item.label] = locale
            }
        }
        let installedLabels = ChatInputDictationSpeechAnalyzer.installedAfterRead(Set(installed.keys), healsBeforeRead: healsBeforeRead)
        DispatchQueue.main.async {
            // Again on main, where heals happen: one between the line above and this one counts too.
            ChatInputDictationSpeechAnalyzer.installedLanguages = ChatInputDictationSpeechAnalyzer.installedAfterRead(installedLabels, healsBeforeRead: healsBeforeRead)
        }
        return (SpeechAnalyzerLanguages(supported: supported, installed: installedLabels), installed.filter { installedLabels.contains($0.key) })
    }

    /// `languages(candidates:)`, answered on the main queue.
    @available(iOS 26.0, *)
    static func languages(candidates: [(label: String, locale: Locale)], completion: @escaping (_ languages: SpeechAnalyzerLanguages, _ installedLocales: [String: Locale]) -> Void) {
        Task {
            let read = await ChatInputDictationSpeechAnalyzer.languages(candidates: candidates)
            DispatchQueue.main.async {
                completion(read.languages, read.installedLocales)
            }
        }
    }

    /// Languages whose install is asked for or done in this launch (a repeated ask is harmless, "the system consolidates
    /// download and installation requests", but each dictation would ask again). A failed one is let go, so a later
    /// dictation asks again. Main queue.
    private static var requestedInstalls: Set<String> = []

    /// Asks iOS to download and install Apple's model for `language` (a tinylid label) in the locale `locale` names, as
    /// SpeechAnalyzer supports it with the candidate's region first (`DictationStandInLocale.choose` over the supported
    /// locales, as the installed lookup will find it). `asker`: a dictation, with the person's dictation languages
    /// (never released for it), or a message. On any network: Apple's model downloads as the system does it (no Wi-Fi
    /// gate of ours).
    ///
    /// No locale needs reserving first: `assetInstallationRequest(supporting:)` "automatically reserves those locales"
    /// (Apple's AssetInventory docs), and throws when that "would exceed `maximumReservedLocales`" (a number that "may
    /// vary between devices according to storage space"). A message asks only when that costs no reservation
    /// (`SpeechAnalyzerGate.mayRequestInstall`) and never releases one. For a dictation, only when the request itself
    /// throws the reservation limit (`tooManyAssetLocalesAllocated`) with the reservations full, one reserved locale of a
    /// language neither being installed nor the person's is released (`SpeechAnalyzerGate.reservationToRelease`;
    /// "Unsubscribes from any assets that depended on the locale"; "the system will remove the assets at a later time")
    /// and the request is made once more; with none to release, nothing is installed. Any other error, or a failed
    /// download, releases nothing. The reservations the request made are recorded as this app's (released when the flag
    /// is off, `releaseOurReservations`). A request that answers nil (nothing to install) makes the locale count as
    /// installed from the next dictation (`isInstalled`), unless its language's mark healed for a definite failure in this
    /// launch (`nothingToInstallFailed` with `.failed`; a timeout's heal doesn't stop it). Logged at each step. Main
    /// queue.
    @available(iOS 26.0, *)
    static func requestInstall(language: String, locale: Locale?, asker: SpeechAnalyzerGate.InstallAsker) {
        guard !ChatInputDictationSpeechAnalyzer.requestedInstalls.contains(language) else {
            dictationLog("SpeechAnalyzer \(language): its install was asked for already in this launch")
            return
        }
        ChatInputDictationSpeechAnalyzer.requestedInstalls.insert(language)
        let deviceRegion = dictationDeviceRegion()
        let failed: () -> Void = {
            DispatchQueue.main.async {
                ChatInputDictationSpeechAnalyzer.requestedInstalls.remove(language)
            }
        }
        let recordReservations: (_ before: [String], _ after: [String]) -> Void = { before, after in
            let made = SpeechAnalyzerGate.newReservations(before: before, after: after)
            guard !made.isEmpty else {
                return
            }
            DispatchQueue.main.async {
                ChatInputDictationSpeechAnalyzer.reservationRecord.record(made)
            }
        }
        let forgetReservation: (String) -> Void = { identifier in
            DispatchQueue.main.async {
                ChatInputDictationSpeechAnalyzer.reservationRecord.forget(identifier)
            }
        }
        Task {
            let supported = await DictationTranscriber.supportedLocales
            guard let choice = DictationStandInLocale.choose(language: language, candidate: locale, deviceRegion: deviceRegion, available: supported) else {
                dictationLog("SpeechAnalyzer \(language): no supported locale to install")
                failed()
                return
            }
            let maximum = AssetInventory.maximumReservedLocales
            let reservedBefore = await AssetInventory.reservedLocales.map(\.identifier)
            guard SpeechAnalyzerGate.mayRequestInstall(asker: asker, locale: choice.locale.identifier, reserved: reservedBefore, maximum: maximum) else {
                dictationLog("SpeechAnalyzer \(language): no room for \(choice.locale.identifier) (reserved \(reservedBefore) of \(maximum)): a message's install releases nothing, not asked")
                failed()
                return
            }
            let module = AnalyzerRecognizer.transcriber(locale: choice.locale)
            var request: AssetInstallationRequest?
            for attempt in 0 ..< 2 {
                let before = await AssetInventory.reservedLocales.map(\.identifier)
                do {
                    let made = try await AssetInventory.assetInstallationRequest(supporting: [module])
                    let after = await AssetInventory.reservedLocales.map(\.identifier)
                    recordReservations(before, after)
                    guard let made else {
                        let isMarked = ChatInputDictationSpeechAnalyzer.markInstalled(choice.locale)
                        let status = await AssetInventory.status(forModules: [module])
                        if isMarked {
                            dictationLog("SpeechAnalyzer \(language): nothing to install for \(choice.locale.identifier) (status \(status)): counted as installed from the next dictation")
                        } else {
                            // Its mark healed in this launch (its model didn't run): not counted again, and the install
                            // stays asked for, so no dictation or message pays that failed make again (I2).
                            dictationLog("SpeechAnalyzer \(language): nothing to install for \(choice.locale.identifier) (status \(status)), but its model didn't run after such an answer in this launch: not counted as installed")
                        }
                        return
                    }
                    request = made
                    break
                } catch {
                    let reserved = await AssetInventory.reservedLocales.map(\.identifier)
                    let isReservationLimit = (error as? SFSpeechError)?.code == .tooManyAssetLocalesAllocated
                    dictationLog("SpeechAnalyzer \(language): the install request for \(choice.locale.identifier) failed: \(error)\(isReservationLimit ? " (the reservation limit)" : ""); reserved \(reserved) of \(maximum)")
                    guard attempt == 0, let released = SpeechAnalyzerGate.reservationToRelease(asker: asker, isReservationLimit: isReservationLimit, reserved: reserved, maximum: maximum, installing: language) else {
                        failed()
                        return
                    }
                    let didRelease = await AssetInventory.release(reservedLocale: Locale(identifier: released))
                    if didRelease {
                        forgetReservation(released)
                    }
                    dictationLog("SpeechAnalyzer \(language): released the reservation of \(released) (\(didRelease)) to make room; asking again")
                }
            }
            guard let request else {
                failed()
                return
            }
            dictationLog("SpeechAnalyzer \(language): installing \(choice.locale.identifier) (\(choice.reason.rawValue))")
            do {
                try await request.downloadAndInstall()
                dictationLog("SpeechAnalyzer \(language): \(choice.locale.identifier) installed: the next dictation uses it")
            } catch {
                dictationLog("SpeechAnalyzer \(language): the download of \(choice.locale.identifier) failed: \(error); asked again by a later dictation")
                failed()
            }
        }
    }

    /// Transcribes `samples` (16 kHz mono, a dictation's capture or a decoded message) with SpeechAnalyzer in `language`
    /// (`locale` the given one, as the live recognizer takes it): its final text with each word's times from the first
    /// sample. Nil when it can't be made, fails, writes nothing, is cancelled, or goes `noProgressTimeout` seconds without
    /// progress (Apple's recognizers may never answer after silence): counted from the call (a recognizer whose making
    /// never returns), again once the audio is in, and from each result. `completion` once, on the main queue. Call on
    /// the main queue; returns its cancel (any queue).
    @available(iOS 26.0, *)
    static func transcribe(language: String, locale: Locale, samples: [Float], noProgressTimeout: Double = 5.0, completion: @escaping (DictationTranscript?) -> Void) -> () -> Void {
        /// Main queue only.
        final class Run: @unchecked Sendable {
            var isDone = false
            var recognizer: AnalyzerRecognizer?
            var latest: DictationTranscript?
            var lastProgress = CFAbsoluteTimeGetCurrent()
            var watchdog: DispatchSourceTimer?
        }
        let run = Run()
        let end: (DictationTranscript?) -> Void = { transcript in
            guard !run.isDone else {
                return
            }
            run.isDone = true
            run.watchdog?.cancel()
            run.watchdog = nil
            run.recognizer?.cancel()
            run.recognizer = nil
            completion(transcript.flatMap { $0.text.isEmpty ? nil : DictationTranscript(finalized: $0.text, volatile: "", segments: $0.segments) })
        }
        let callbacks = DictationRecognizerCallbacks(queue: DispatchQueue.main, update: { transcript in
            run.latest = transcript
            run.lastProgress = CFAbsoluteTimeGetCurrent()
        }, completed: {
            // Its last results are final now.
            end(run.latest)
        }, failed: {
            dictationLog("SpeechAnalyzer pass \(language): failed")
            if !run.isDone {
                ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: language, why: "its pass failed", miss: .failed)
            }
            end(nil)
        })
        let start = CFAbsoluteTimeGetCurrent()
        // Armed now: a recognizer whose making never returns is given up on too.
        let watchdog = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        watchdog.schedule(deadline: .now() + 0.5, repeating: 0.5)
        watchdog.setEventHandler {
            if CFAbsoluteTimeGetCurrent() - run.lastProgress > noProgressTimeout {
                dictationLog("SpeechAnalyzer pass \(language): no progress in \(noProgressTimeout) s: given up on")
                // One that wrote words before it stalled ran: its mark stays (deferred minor 2).
                if !run.isDone, let miss = ChatInputDictationSpeechAnalyzer.missAfterNoProgress(wroteSomething: !(run.latest?.text.isEmpty ?? true)) {
                    ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: language, why: "its pass went \(noProgressTimeout) s without progress", miss: miss)
                }
                end(nil)
            }
        }
        run.watchdog = watchdog
        watchdog.resume()
        Task {
            let made = await AnalyzerRecognizer.make(language: language, locale: locale, callbacks: callbacks)
            DispatchQueue.main.async {
                guard let recognizer = made.recognizer else {
                    dictationLog("SpeechAnalyzer pass \(language): no recognizer (\(String(describing: made.refusal)))")
                    if !run.isDone {
                        // Not made for now (the analyzer didn't start, no audio format): a timeout, which doesn't stick
                        // for the launch (the user, 2026-11-21: "Count as timeouts"); no model for it: a failure.
                        ChatInputDictationSpeechAnalyzer.nothingToInstallFailed(language: language, why: "no recognizer for its pass", miss: made.refusal == .unavailableNow ? .timedOut : .failed)
                    }
                    end(nil)
                    return
                }
                guard !run.isDone else {
                    recognizer.cancel()
                    return
                }
                run.recognizer = recognizer
                // Off the main queue (the review's M2): the recognizer converts and hands over each second on its
                // feed queue, the finish queued behind them.
                recognizer.appendAll(samples, piece: DictationAudioStore.sampleRate)
                recognizer.finish()
                recognizer.whenFed {
                    guard !run.isDone else {
                        return
                    }
                    // The audio is in: the no-progress time counts from here.
                    run.lastProgress = CFAbsoluteTimeGetCurrent()
                    dictationLog("SpeechAnalyzer pass \(language) (\(recognizer.locale.identifier)): \(String(format: "%.1f", Double(samples.count) / Double(DictationAudioStore.sampleRate))) s given in \(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())) ms")
                }
            }
        }
        return {
            DispatchQueue.main.async {
                end(nil)
            }
        }
    }

    /// Message transcription's SpeechAnalyzer (`MessageTranscriber.Analyzer`) when it is forced (`forced`, from
    /// `ChatInputDictationModels.isSpeechAnalyzerForced`): nil, with why for the log, before iOS 26 or with Speech
    /// Recognition refused (as without the flag). `candidates`: the message's (the app's, the keyboards', the device's
    /// languages), for the installed check and an install's locale. `languages` answers from a task (the transcriber
    /// waits for it at most `MessageTranscriber.Configuration.analyzerReadTimeout`); `transcribe` blocks the
    /// transcriber's queue (never the main queue, where SpeechAnalyzer's own work is driven); an install asked for a
    /// message never releases a reservation and needs room (`SpeechAnalyzerGate.InstallAsker.message`).
    public static func messageAnalyzer(forced: Bool, candidates: [Locale]) -> (analyzer: MessageTranscriber.Analyzer?, off: String?) {
        guard forced else {
            return (nil, "flag off")
        }
        guard #available(iOS 26.0, *) else {
            return (nil, "before iOS 26")
        }
        if dictationSpeechRecognitionRefused() {
            return (nil, "speech recognition refused")
        }
        var labeled: [(label: String, locale: Locale)] = []
        for locale in candidates {
            let label = DictationLanguageLabel.label(forIdentifier: locale.identifier)
            if !labeled.contains(where: { $0.label == label }) {
                labeled.append((label, locale))
            }
        }
        let localeByLabel = Dictionary(labeled.map { ($0.label, $0.locale) }, uniquingKeysWith: { first, _ in first })
        let analyzer = MessageTranscriber.Analyzer(languages: { completion in
            Task {
                let read = await ChatInputDictationSpeechAnalyzer.languages(candidates: labeled)
                completion(read.languages)
            }
        }, transcribe: { language, samples, isCancelled in
            /// Written on the main queue; `value` read after the semaphore.
            final class Box: @unchecked Sendable {
                var value: DictationTranscript?
                var cancel: (() -> Void)?
            }
            let box = Box()
            let semaphore = DispatchSemaphore(value: 0)
            let locale = localeByLabel[language] ?? Locale(identifier: language)
            DispatchQueue.main.async {
                box.cancel = ChatInputDictationSpeechAnalyzer.transcribe(language: language, locale: locale, samples: samples, completion: { transcript in
                    box.value = transcript
                    semaphore.signal()
                })
            }
            var didCancel = false
            while semaphore.wait(timeout: .now() + 0.1) == .timedOut {
                if !didCancel && isCancelled() {
                    // A dictation, a memory warning: the job goes; the pass answers nil at once.
                    didCancel = true
                    DispatchQueue.main.async {
                        box.cancel?()
                    }
                }
            }
            return didCancel ? nil : box.value
        }, requestModel: { language in
            DispatchQueue.main.async {
                ChatInputDictationSpeechAnalyzer.requestInstall(language: language, locale: localeByLabel[language], asker: .message)
            }
        })
        return (analyzer, nil)
    }
}
