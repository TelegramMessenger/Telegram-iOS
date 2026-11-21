import Foundation
import AVFoundation
import CoreMedia
import Speech
import ChatInputDictationEngine

/// Apple's recognizers as the on-device stand-in that writes while a tinyasr pack downloads (the user's decisions,
/// 2026-11-18; `DictationCoordinator`'s stand-in). Without "Force SpeechAnalyzer" Apple is never a route; with it,
/// `AnalyzerRecognizer` is also the recognizer of a system route (`ChatInputDictationSpeechAnalyzer`). The audio never
/// leaves the phone:
/// - iOS 26+: SpeechAnalyzer's `DictationTranscriber`, only when Apple's model for the locale is installed already
///   (`AssetInventory`); its download is never asked for. It needs no Speech Recognition permission: Apple's "Asking
///   Permission to Use Speech Recognition" says that process "only applies to speech recognition using
///   SFSpeechRecognizer", and that SpeechAnalyzer's transcribers "don't send audio data of the user's voice to Apple's
///   servers".
/// - Otherwise `SFSpeechRecognizer`, only when it recognizes the locale on device (`supportsOnDeviceRecognition`), with
///   `requiresOnDeviceRecognition`, and only when Speech Recognition is granted already: dictation never asks for it
///   (the user's decision, 2026-11-18: "Only if already granted"). Not determined yet: no `SFSpeechRecognizer` stand-in.
/// - Speech recognition denied or restricted: no stand-in on either path (the person said no to it).
/// - On either path, the given locale first; when that path doesn't have it on the phone, any locale of the same language
///   it does have (`DictationStandInLocale`: the candidate's region, the device's, then any). A language found outside
///   the candidates comes without a region ("pt"), which Apple maps to one region's model (pt_PT) when the phone may have
///   another's (pt_BR): item 7, the user, 2026-11-18.
///
/// Nil when neither can; what each path found not on this phone is remembered for the launch
/// (`ChatInputDictationStandInMemory`, which `appleStandInsRuledOut` reads at each dictation). Word times
/// (`DictationTranscript.segments`) count from the first sample appended, which the coordinator makes the capture's
/// first by replaying it: the analyzer's `audioTimeRange` runs (its input is one contiguous stream from time 0) and
/// `SFTranscriptionSegment`'s timestamps (seconds from "the beginning of the audio content"). `callbacks.queue` is the
/// main queue; called on it.
func makeAppleDictationStandIn(language: String, locale: Locale, callbacks: DictationRecognizerCallbacks, completion: @escaping (DictationRecognizing?) -> Void) {
    let status = SFSpeechRecognizer.authorizationStatus()
    if status == .denied || status == .restricted {
        dictationLog("stand-in: speech recognition \(status == .denied ? "denied" : "restricted")")
        completion(nil)
        return
    }
    let useSpeechFramework: () -> Void = {
        // Only if already granted: never a prompt from dictation. Read now, not remembered: granted later (by the
        // app's other speech use, or in Settings), the next dictation has it.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            dictationLog("stand-in: speech recognition not granted: no SFSpeechRecognizer stand-in")
            completion(nil)
            return
        }
        guard let chosen = speechFrameworkStandInLocale(language: language, locale: locale), let recognizer = SFSpeechRecognizer(locale: chosen.locale) else {
            dictationLog("stand-in: no on-device SFSpeechRecognizer for \(language) (given \(locale.identifier))")
            ChatInputDictationStandInMemory.launch.record(.notOnDevice, path: .speechFramework, language: language)
            completion(nil)
            return
        }
        guard let standIn = SpeechFrameworkRecognizer(language: language, recognizer: recognizer, callbacks: callbacks) else {
            dictationLog("stand-in: SFSpeechRecognizer for \(chosen.locale.identifier) isn't available")
            completion(nil)
            return
        }
        dictationLog("stand-in: SFSpeechRecognizer on device for \(language): \(chosen.locale.identifier) (\(chosen.why))")
        completion(standIn)
    }
    if #available(iOS 26.0, *) {
        Task {
            let made = await AnalyzerRecognizer.make(language: language, locale: locale, callbacks: callbacks)
            DispatchQueue.main.async {
                if let recognizer = made.recognizer {
                    dictationLog("stand-in: SpeechAnalyzer for \(language): \(recognizer.locale.identifier)")
                    completion(recognizer)
                } else {
                    if let refusal = made.refusal {
                        ChatInputDictationStandInMemory.launch.record(refusal, path: .analyzer, language: language)
                    }
                    useSpeechFramework()
                }
            }
        }
    } else {
        useSpeechFramework()
    }
}

/// The languages, of `languages` (tinylid labels), Apple's stand-in can't write in this dictation, known before it is
/// asked for, so it isn't: `ChatInputDictationStandInMemory.ruledOut`, with Speech Recognition's status read now. The
/// coordinator calls it (`Configuration.standInsRuledOut`) only when it first considers a stand-in in a dictation, so
/// only while a pack downloads. Main queue.
func appleStandInsRuledOut(among languages: Set<String>) -> Set<String> {
    let permission: ChatInputDictationSpeechPermission
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
        permission = .granted
    case .denied, .restricted:
        permission = .refused
    case .notDetermined:
        permission = .notGranted
    @unknown default:
        permission = .notGranted
    }
    var hasAnalyzer = false
    if #available(iOS 26.0, *) {
        hasAnalyzer = true
    }
    return ChatInputDictationStandInMemory.launch.ruledOut(among: languages, hasAnalyzer: hasAnalyzer, permission: permission)
}

/// The locale the `SFSpeechRecognizer` stand-in writes `language` in: the given one when it is recognized on device,
/// else another of the language's that is (`DictationStandInLocale`), with why. Found once per language and given locale
/// for the launch (`ChatInputDictationStandInMemory.speechFrameworkLocale`): it makes a recognizer for each of the
/// language's supported locales. Call only once Speech Recognition is granted (before, `supportsOnDeviceRecognition`
/// may read false). Main queue.
func speechFrameworkStandInLocale(language: String, locale: Locale) -> (locale: Locale, why: String)? {
    return ChatInputDictationStandInMemory.launch.speechFrameworkLocale(language: language, locale: locale, find: {
        if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition {
            return (locale, "the given locale")
        }
        // Recognizers are made only for the language's locales.
        let onDevice = SFSpeechRecognizer.supportedLocales().filter { supported in
            DictationLanguageLabel.label(forIdentifier: supported.identifier) == language && SFSpeechRecognizer(locale: supported)?.supportsOnDeviceRecognition == true
        }
        guard let choice = DictationStandInLocale.choose(language: language, candidate: locale, deviceRegion: dictationDeviceRegion(), available: Array(onDevice)) else {
            return nil
        }
        return (choice.locale, "\(choice.reason.rawValue); \(locale.identifier) isn't on device")
    })
}

/// The phone's region code ("BR"), for the stand-in's locale and SpeechAnalyzer's install.
func dictationDeviceRegion() -> String? {
    return (Locale.current as NSLocale).countryCode
}

/// Why one of Apple's recognizers can't stand in for a language (`makeAppleDictationStandIn`).
enum ChatInputDictationStandInRefusal: Equatable {
    /// It doesn't run the language on this phone: SpeechAnalyzer's locale is unsupported or Apple's model for it isn't
    /// installed; `SFSpeechRecognizer` has no recognizer for it, or none on device.
    case notOnDevice
    /// Speech Recognition denied, restricted, or not granted yet (dictation never asks for it).
    case notAuthorized
    /// What may pass: a recognizer not available now, a model being downloaded, an analyzer that didn't start.
    case unavailableNow
}

/// Apple's two recognizers, as the stand-in tries them.
enum ChatInputDictationStandInPath {
    /// SpeechAnalyzer's `DictationTranscriber` (iOS 26+; no permission).
    case analyzer
    /// `SFSpeechRecognizer` (only with Speech Recognition granted already).
    case speechFramework
}

/// Speech Recognition denied or restricted: the person said no to speech recognition, so neither the stand-in nor a
/// forced SpeechAnalyzer runs (the stand-in's ruling, kept for the flag), though SpeechAnalyzer needs no permission.
func dictationSpeechRecognitionRefused() -> Bool {
    let status = SFSpeechRecognizer.authorizationStatus()
    return status == .denied || status == .restricted
}

/// Speech Recognition as dictation reads it, fresh at each dictation (never remembered).
enum ChatInputDictationSpeechPermission {
    case granted
    /// Not determined yet: dictation never asks.
    case notGranted
    /// Denied or restricted: no stand-in on either path.
    case refused
}

/// What Apple's stand-in found it can't do on this phone, per path and language (tinylid label), for the app's launch:
/// a dictation during a pack's download doesn't ask again for a language neither path can write, so the download line
/// doesn't hide and come back (the user's call, 2026-11-18). Only `notOnDevice` is kept: never a permission (read fresh
/// at each dictation), nor what may pass.
struct ChatInputDictationStandInMemory {
    /// This launch's. Main queue.
    static var launch = ChatInputDictationStandInMemory()

    /// SpeechAnalyzer's locale unsupported or Apple's model not installed.
    private(set) var analyzerNotOnDevice: Set<String> = []
    /// No `SFSpeechRecognizer` for the locale, or none on device (read only once Speech Recognition is granted).
    private(set) var speechFrameworkNotOnDevice: Set<String> = []

    /// The `SFSpeechRecognizer` stand-in's locale, by language and given locale, `value` nil for none on device: found
    /// by making a recognizer for each of the language's supported locales on the main queue, so once for the launch,
    /// as `speechFrameworkNotOnDevice` is. Filled only once Speech Recognition is granted (before, on-device support may
    /// read false).
    private struct SpeechFrameworkLocale {
        let value: (locale: Locale, why: String)?
    }
    private var speechFrameworkLocales: [String: SpeechFrameworkLocale] = [:]

    /// The `SFSpeechRecognizer` stand-in's locale for `language` given `locale` (`speechFrameworkStandInLocale`):
    /// `find` only the first time in the launch.
    mutating func speechFrameworkLocale(language: String, locale: Locale, find: () -> (locale: Locale, why: String)?) -> (locale: Locale, why: String)? {
        let key = "\(language) \(locale.identifier)"
        if let known = self.speechFrameworkLocales[key] {
            return known.value
        }
        let value = find()
        self.speechFrameworkLocales[key] = SpeechFrameworkLocale(value: value)
        return value
    }

    mutating func record(_ refusal: ChatInputDictationStandInRefusal, path: ChatInputDictationStandInPath, language: String) {
        guard refusal == .notOnDevice else {
            return
        }
        switch path {
        case .analyzer:
            self.analyzerNotOnDevice.insert(language)
        case .speechFramework:
            self.speechFrameworkNotOnDevice.insert(language)
        }
    }

    /// The languages, of `languages`, neither path can write in this dictation: SpeechAnalyzer can't without it
    /// (`hasAnalyzer` false: before iOS 26) or where it was found not on device; `SFSpeechRecognizer` can't unless
    /// Speech Recognition is granted now, or where it was found not on device. Refused (denied or restricted): all of
    /// them, no stand-in on either path.
    func ruledOut(among languages: Set<String>, hasAnalyzer: Bool, permission: ChatInputDictationSpeechPermission) -> Set<String> {
        if permission == .refused {
            return languages
        }
        return languages.filter { language in
            let analyzerCannot = !hasAnalyzer || self.analyzerNotOnDevice.contains(language)
            let speechFrameworkCannot = permission != .granted || self.speechFrameworkNotOnDevice.contains(language)
            return analyzerCannot && speechFrameworkCannot
        }
    }
}

/// Debug builds: one line per candidate at a dictation's start, whether or not its pack downloads, saying which locale
/// the stand-in would use on this phone on each path, and why, as the stand-in chooses it: SpeechAnalyzer's
/// (`AnalyzerRecognizer.standInLocale`) and `SFSpeechRecognizer`'s (`speechFrameworkStandInLocale`, read only once
/// Speech Recognition is granted), and the permission. Asks for nothing. Main queue.
func logAppleStandInAvailability(candidates: [(language: String, locale: Locale)]) {
    #if DEBUG
    let permission: String
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized:
        permission = "authorized"
    case .denied:
        permission = "denied"
    case .restricted:
        permission = "restricted"
    case .notDetermined:
        permission = "not asked"
    @unknown default:
        permission = "unknown"
    }
    let isAuthorized = SFSpeechRecognizer.authorizationStatus() == .authorized
    var lines: [(language: String, locale: Locale, framework: String)] = []
    for candidate in candidates {
        let framework: String
        if !isAuthorized {
            // Before authorization `supportsOnDeviceRecognition` may read false; the stand-in doesn't use it then.
            framework = "not read (not granted)"
        } else if let chosen = speechFrameworkStandInLocale(language: candidate.language, locale: candidate.locale) {
            framework = "\(chosen.locale.identifier) (\(chosen.why))"
        } else {
            framework = "none on device"
        }
        lines.append((language: candidate.language, locale: candidate.locale, framework: framework))
    }
    Task {
        for line in lines {
            var analyzer = "before iOS 26"
            if #available(iOS 26.0, *) {
                switch await AnalyzerRecognizer.standInLocale(language: line.language, locale: line.locale) {
                case let .chosen(locale, why):
                    analyzer = "\(locale.identifier) (\(why))"
                case let .refused(_, why):
                    analyzer = "none (\(why))"
                }
            }
            dictationLog("stand-in availability \(line.language) (\(line.locale.identifier)): SpeechAnalyzer \(analyzer), SFSpeechRecognizer \(line.framework), permission \(permission)")
        }
    }
    #endif
}

/// 16 kHz mono floats as the buffer Apple's recognizers take.
private let dictationBufferFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000.0, channels: 1, interleaved: false)!

private func dictationBuffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
    guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: dictationBufferFormat, frameCapacity: AVAudioFrameCount(samples.count)), let channel = buffer.floatChannelData?[0] else {
        return nil
    }
    samples.withUnsafeBufferPointer { source in
        if let base = source.baseAddress {
            channel.update(from: base, count: samples.count)
        }
    }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    return buffer
}

final class SpeechFrameworkRecognizer: DictationRecognizing {
    let language: String
    /// The task does not keep its recognizer alive.
    private let recognizer: SFSpeechRecognizer
    private let request: SFSpeechAudioBufferRecognitionRequest
    private var task: SFSpeechRecognitionTask?
    private var isDone = false

    /// `recognizer`: one that recognizes its locale on device. Nil when it isn't available now.
    init?(language: String, recognizer: SFSpeechRecognizer, callbacks: DictationRecognizerCallbacks) {
        guard recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return nil
        }
        self.language = language
        self.recognizer = recognizer
        recognizer.defaultTaskHint = .dictation
        recognizer.queue = OperationQueue.main

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        if #available(iOS 16.0, *) {
            request.addsPunctuation = true
        }
        // On device only: the audio never leaves the phone.
        request.requiresOnDeviceRecognition = true
        self.request = request

        self.task = recognizer.recognitionTask(with: request, resultHandler: { [weak self] result, error in
            guard let self, !self.isDone else {
                return
            }
            if let result {
                let transcription = result.bestTranscription
                let text = transcription.formattedString
                // Partial results may carry no times (all zero): then none (`DictationWordTimes`).
                let segments = DictationWordTimes.segments(text: text, pieces: transcription.segments.map { segment in
                    DictationWordTimes.Piece(range: segment.substringRange, start: segment.timestamp, end: segment.timestamp + segment.duration)
                })
                if result.isFinal {
                    callbacks.update(DictationTranscript(finalized: text, volatile: "", segments: segments))
                    self.isDone = true
                    callbacks.completed()
                } else {
                    // Partial results re-read the whole utterance; only the last word is really still moving.
                    let (stable, tail) = splitLastWord(text)
                    callbacks.update(DictationTranscript(finalized: stable, volatile: tail, segments: segments))
                }
            } else if let error {
                dictationLog("SFSpeechRecognizer error: \(error)")
                self.isDone = true
                callbacks.failed()
            }
        })
    }

    func append(_ samples: [Float]) {
        if let buffer = dictationBuffer(samples) {
            self.request.append(buffer)
        }
    }

    func finish() {
        self.request.endAudio()
    }

    func cancel() {
        self.isDone = true
        self.task?.cancel()
        self.task = nil
    }
}

private func splitLastWord(_ text: String) -> (String, String) {
    guard let range = text.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards) else {
        return ("", text)
    }
    return (String(text[..<range.upperBound]), String(text[range.upperBound...]))
}

/// Appended to, finished and cancelled from the main queue, made on a task of its own. Its audio is converted and handed
/// to the analyzer on a serial queue of its own (`feedQueue`, the review of "Force SpeechAnalyzer", M2: a whole capture
/// or message, or a switch's replay, is never converted on the main queue), user-initiated as the dictation the person
/// watches is (the review of the flag's fix pass, M-d), in order, `finish()` queued behind it; its converter is behind a
/// lock.
@available(iOS 26.0, *)
final class AnalyzerRecognizer: DictationRecognizing, @unchecked Sendable {
    let language: String
    let locale: Locale
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let analyzerFormat: AVAudioFormat
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private var resultsTask: Task<Void, Never>?

    private let feedQueue = DispatchQueue(label: "org.telegram.dictation.speechAnalyzerFeed", qos: .userInitiated)
    private let cancelLock = NSLock()
    private var isCancelled = false

    private let converterLock = NSLock()
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?

    /// The stand-in's transcriber; its assets' status is what `make` and the availability log check.
    static func transcriber(locale: Locale) -> DictationTranscriber {
        return DictationTranscriber(
            locale: locale,
            contentHints: [],
            transcriptionOptions: [.punctuation],
            reportingOptions: [.volatileResults, .frequentFinalization],
            attributeOptions: [.audioTimeRange]
        )
    }

    enum LocaleChoice {
        /// A locale whose model is installed, with why it was chosen.
        case chosen(Locale, String)
        /// None installed for the language: `notOnDevice`; or the given one's model, or the other one chosen, being
        /// downloaded (it may be in later in this launch): `unavailableNow`. With why.
        case refused(ChatInputDictationStandInRefusal, String)
    }

    /// The locale the stand-in writes `language` in with Apple's model installed (its download is never asked for): the
    /// given one, as SpeechAnalyzer maps it (`supportedLocale(equivalentTo:)`), else another installed one of the
    /// language (`DictationStandInLocale`: the candidate's region, the device's, then any).
    static func standInLocale(language: String, locale: Locale) async -> LocaleChoice {
        var given = "\(locale.identifier) unsupported"
        // The given locale's model, or the other one chosen below, being downloaded: it may be in later (`unavailableNow`).
        var isDownloading = false
        if let supportedLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) {
            let status = await AssetInventory.status(forModules: [AnalyzerRecognizer.transcriber(locale: supportedLocale)])
            // `.supported` for a locale whose install request found nothing to install counts too (the device finding).
            if ChatInputDictationSpeechAnalyzer.isInstalled(status, locale: supportedLocale) {
                return .chosen(supportedLocale, status == .installed ? "the given locale" : "the given locale, nothing to install")
            }
            given = "\(supportedLocale.identifier) \(status)"
            isDownloading = status == .downloading
        }
        // With the locales an install request found nothing to install for (its region may not be the given one's).
        let installed = await DictationTranscriber.installedLocales + ChatInputDictationSpeechAnalyzer.installMarks.identifiers(language: language).map { Locale(identifier: $0) }
        if let choice = DictationStandInLocale.choose(language: language, candidate: locale, deviceRegion: dictationDeviceRegion(), available: installed) {
            let status = await AssetInventory.status(forModules: [AnalyzerRecognizer.transcriber(locale: choice.locale)])
            if ChatInputDictationSpeechAnalyzer.isInstalled(status, locale: choice.locale) {
                return .chosen(choice.locale, "\(choice.reason.rawValue); \(given)")
            }
            given += ", \(choice.locale.identifier) \(status)"
            isDownloading = isDownloading || status == .downloading
        }
        return .refused(isDownloading ? .unavailableNow : .notOnDevice, "none installed; \(given)")
    }

    /// No recognizer when no locale of the language has Apple's model installed: `notOnDevice`; or when the one it would
    /// use is being downloaded, or the analyzer didn't start (no audio format, its start threw): `unavailableNow`, which
    /// the heal of a "nothing to install" mark counts as a timeout (the user, 2026-11-21).
    static func make(language: String, locale: Locale, callbacks: DictationRecognizerCallbacks) async -> (recognizer: AnalyzerRecognizer?, refusal: ChatInputDictationStandInRefusal?) {
        let chosenLocale: Locale
        switch await AnalyzerRecognizer.standInLocale(language: language, locale: locale) {
        case let .chosen(value, why):
            dictationLog("DictationTranscriber for \(language): \(value.identifier) (\(why))")
            chosenLocale = value
        case let .refused(refusal, why):
            dictationLog("DictationTranscriber for \(language): none (\(why))")
            return (nil, refusal)
        }
        let transcriber = AnalyzerRecognizer.transcriber(locale: chosenLocale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            dictationLog("SpeechAnalyzer: no audio format")
            return (nil, .unavailableNow)
        }
        dictationLog("SpeechAnalyzer format: \(format)")
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.prepareToAnalyze(in: format)
            try await analyzer.start(inputSequence: stream)
        } catch {
            dictationLog("SpeechAnalyzer start failed: \(error)")
            continuation.finish()
            return (nil, .unavailableNow)
        }
        return (AnalyzerRecognizer(language: language, locale: chosenLocale, transcriber: transcriber, analyzer: analyzer, format: format, continuation: continuation, callbacks: callbacks), nil)
    }

    private init(language: String, locale: Locale, transcriber: DictationTranscriber, analyzer: SpeechAnalyzer, format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation, callbacks: DictationRecognizerCallbacks) {
        self.language = language
        self.locale = locale
        self.transcriber = transcriber
        self.analyzer = analyzer
        self.analyzerFormat = format
        self.inputContinuation = continuation

        self.resultsTask = Task {
            var finalized = ""
            var finalizedPieces: [DictationWordTimes.Piece] = []
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    // The result's runs, placed after the text finalized before it.
                    let pieces = AnalyzerRecognizer.pieces(result.text, offset: (finalized as NSString).length)
                    let update: DictationTranscript
                    if result.isFinal {
                        finalized += text
                        finalizedPieces += pieces
                        update = DictationTranscript(finalized: finalized, volatile: "", segments: DictationWordTimes.segments(text: finalized, pieces: finalizedPieces))
                    } else {
                        update = DictationTranscript(finalized: finalized, volatile: text, segments: DictationWordTimes.segments(text: finalized + text, pieces: finalizedPieces + pieces))
                    }
                    callbacks.queue.async {
                        callbacks.update(update)
                    }
                }
                callbacks.queue.async {
                    callbacks.completed()
                }
            } catch {
                dictationLog("SpeechAnalyzer results failed: \(error)")
                callbacks.queue.async {
                    callbacks.failed()
                }
            }
        }
    }

    /// Each run's audio time range (seconds on the analyzer's timeline: from the first sample appended), its range in
    /// UTF-16 `offset` later.
    private static func pieces(_ text: AttributedString, offset: Int) -> [DictationWordTimes.Piece] {
        var pieces: [DictationWordTimes.Piece] = []
        for run in text.runs {
            guard let timeRange = run[AttributeScopes.SpeechAttributes.TimeRangeAttribute.self] else {
                continue
            }
            let range = NSRange(run.range, in: text)
            pieces.append(DictationWordTimes.Piece(range: NSRange(location: range.location + offset, length: range.length), start: timeRange.start.seconds, end: timeRange.end.seconds))
        }
        return pieces
    }

    func append(_ samples: [Float]) {
        self.feedQueue.async {
            self.feed(samples)
        }
    }

    /// `samples` in pieces of `piece`, cut and converted on the feed queue.
    func appendAll(_ samples: [Float], piece: Int) {
        self.feedQueue.async {
            var offset = 0
            while offset < samples.count && !self.cancelled {
                let next = min(offset + piece, samples.count)
                self.feed(Array(samples[offset ..< next]))
                offset = next
            }
        }
    }

    /// `completion` on the main queue once everything appended before has been handed to the analyzer.
    func whenFed(_ completion: @escaping () -> Void) {
        self.feedQueue.async {
            DispatchQueue.main.async(execute: completion)
        }
    }

    private var cancelled: Bool {
        self.cancelLock.lock()
        defer {
            self.cancelLock.unlock()
        }
        return self.isCancelled
    }

    /// On the feed queue.
    private func feed(_ samples: [Float]) {
        guard !self.cancelled, let buffer = dictationBuffer(samples), let converted = self.convert(buffer) else {
            return
        }
        // No start time: contiguous with what came before, so the timeline starts at the first sample.
        self.inputContinuation.yield(AnalyzerInput(buffer: converted))
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let inputFormat = buffer.format
        if inputFormat == self.analyzerFormat {
            return buffer
        }
        self.converterLock.lock()
        defer {
            self.converterLock.unlock()
        }
        if self.converter == nil || self.converterInputFormat != inputFormat {
            self.converter = AVAudioConverter(from: inputFormat, to: self.analyzerFormat)
            self.converter?.primeMethod = .none
            self.converterInputFormat = inputFormat
        }
        guard let converter = self.converter else {
            return nil
        }
        let ratio = self.analyzerFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let output = AVAudioPCMBuffer(pcmFormat: self.analyzerFormat, frameCapacity: capacity) else {
            return nil
        }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error, withInputFrom: { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        })
        if status == .error || output.frameLength == 0 {
            return nil
        }
        return output
    }

    func finish() {
        // Behind the audio still being converted; nothing once cancelled.
        self.feedQueue.async {
            guard !self.cancelled else {
                return
            }
            self.inputContinuation.finish()
            let analyzer = self.analyzer
            Task {
                try? await analyzer.finalizeAndFinishThroughEndOfInput()
            }
        }
    }

    func cancel() {
        self.cancelLock.lock()
        self.isCancelled = true
        self.cancelLock.unlock()
        self.inputContinuation.finish()
        self.resultsTask?.cancel()
        let analyzer = self.analyzer
        Task {
            await analyzer.cancelAndFinishNow()
        }
    }
}
