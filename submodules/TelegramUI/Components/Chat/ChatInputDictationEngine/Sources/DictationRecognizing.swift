import Foundation

/// Why a dictation ended without text.
public enum DictationFailure: Error, Equatable {
    /// Apple's speech recognition permission was refused (only asked for when Apple's recognizer is needed).
    case speechDenied
    /// No recognizer could be made (no model, or the system has none for the language).
    case unavailable
    /// No recognizer now, though one may be made later: Apple's model being downloaded, an analyzer that didn't start
    /// (no audio format, its start threw). As `unavailable` but for the heal of a "nothing to install" mark, which it
    /// doesn't make stick for the launch (`SpeechAnalyzerMiss.timedOut`; the user, 2026-11-21: "Count as timeouts").
    case unavailableNow
    case generic
}

/// Where a recognizer reports, always on `queue`. Recognizers hand it to their own tasks and queues, and its closures
/// are only ever called on `queue`, which is what makes sending it safe.
public struct DictationRecognizerCallbacks: @unchecked Sendable {
    public let queue: DispatchQueue
    /// The running transcript. An update reflects all the audio appended before it was produced; the first one after
    /// the recognizer is made reflects all of the recording it was given (the coordinator hands that over in one append).
    public let update: (DictationTranscript) -> Void
    /// The final result has been delivered, after `finish()`.
    public let completed: () -> Void
    public let failed: () -> Void
    /// A recognizer given several languages settled on this one (tinyasr's `language` event).
    public let languageChanged: ((String) -> Void)?
    /// The samples it has processed so far, after each piece of audio it gets through, whether or not its text changed
    /// (after that piece's `update`): how far behind the audio it was given it is. tinyasr's; Apple's report none.
    public let consumed: ((Int) -> Void)?

    public init(queue: DispatchQueue, update: @escaping (DictationTranscript) -> Void, completed: @escaping () -> Void, failed: @escaping () -> Void, languageChanged: ((String) -> Void)? = nil, consumed: ((Int) -> Void)? = nil) {
        self.queue = queue
        self.update = update
        self.completed = completed
        self.failed = failed
        self.languageChanged = languageChanged
        self.consumed = consumed
    }
}

/// One recognizer on a route: tinyasr's (one or more languages), or Apple's (in the app). Every call arrives on the
/// coordinator's queue.
public protocol DictationRecognizing: AnyObject {
    /// The tinylid label of the language it writes now.
    var language: String { get }
    /// More audio, 16 kHz mono in -1...1.
    func append(_ samples: [Float])
    /// No more audio: finalize, then `completed`.
    func finish()
    /// Stop; no more callbacks.
    func cancel()
    /// Whether `finish()` is always followed by `completed` (or `failed`), however long the audio it still has to get
    /// through: then no no-answer timeout cuts it off. tinyasr does; Apple's recognizers may never answer after silence.
    var answersFinish: Bool { get }
}

public extension DictationRecognizing {
    var answersFinish: Bool {
        return false
    }
}

/// Makes the recognizer for a route, which may take a while (a model loads, or downloads). `downloading` (at most once,
/// before `completion`) says the recognizer waits for its pack to download: nothing on the device serves it yet.
/// `downloading` and `completion` may be called on any queue. Returns its cancel, which the coordinator calls only when
/// a switch replaces the recognizer still being made (a pack downloading for a language the person didn't speak), never
/// on cancel or the end of a dictation: a download then finishes for next time.
public typealias DictationRecognizerMaker = (_ route: SpeechRoute, _ callbacks: DictationRecognizerCallbacks, _ downloading: @escaping () -> Void, _ completion: @escaping (Result<DictationRecognizing, DictationFailure>) -> Void) -> () -> Void

/// Makes a stand-in that writes `language` while the route's pack downloads (Apple's, on device only, in the app): nil
/// when there can be none (no permission, no on-device model for the language). Called once per language and stand-in;
/// `completion` may be called on any queue, once, possibly later (the app's maker checks Apple's model asynchronously).
public typealias DictationStandInMaker = (_ language: String, _ callbacks: DictationRecognizerCallbacks, _ completion: @escaping (DictationRecognizing?) -> Void) -> Void

/// Which language some speech is in: probabilities by tinylid label, nil when there is no model. `completion` may be
/// called on any queue.
public protocol DictationLanguageIdentifying {
    func identify(_ samples: [Float], exact: Bool, completion: @escaping ([String: Double]?) -> Void)
}
