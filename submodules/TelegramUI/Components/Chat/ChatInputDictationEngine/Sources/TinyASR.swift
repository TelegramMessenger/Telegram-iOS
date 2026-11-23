import Foundation
import TinyASR

/// What this build's tinyasr knows (`third-party/tinyasr`).
public enum TinyASRLibrary {
    /// The languages the app writes with tinyasr, as the dictation's labels (tinylid's): a pack the server lists for any
    /// other is ignored. Since version 3 a pack names its own codes ("uz-Latn"; `TinyASRModels.languages`), which
    /// `TinyASRLanguageCodes` maps to and from these.
    public static let languages: Set<String> = ["en", "ru", "uk", "es", "it", "pt", "uz", "fa", "km"]

    /// The library's version (its API and the model files it reads, `tinyasr_version()`): what the app asks the server's
    /// list for, so it is only offered files this build can read.
    public static let version: UInt32 = tinyasr_version()
}

/// A tinyasr model pack, as the server lists it (`messages.getTranscriptionModels`): `languages` are its record's as the
/// dictation's labels (`SpeechModelRecord.labels`: "uz" for a record listing the Uzbek scripts), the line's own
/// languages (English is listed only by en-ru-uk, though every pack writes it), and the caller picks the pack for a
/// language from those. `name` ("en-ru-uk", the file's name without ".tzf") is for logs.
public struct TinyASRPack: Hashable {
    public let name: String
    public let languages: [String]

    public init(name: String, languages: [String]) {
        self.name = name
        self.languages = languages
    }
}

public enum TinyASRError: Error, Equatable {
    /// The model files were rejected, with tinyasr's reason.
    case load(String)
}

/// How a step's tasks run on GCD.
public enum TinyASRParallelism {
    /// At most `threads` at once.
    case capped
    /// All of them handed to `concurrentPerform`, which runs as many at once as there are free cores. The width before
    /// the review of the threads change, kept for the device benchmark only.
    case uncapped
}

/// One models object's parallel-for: its width, and with `countsTasks` (tests only) its steps counted, so a test sees
/// that they went through GCD and how many tasks (capped: workers) ran at once. Counting takes a lock per step and two
/// per worker, which the app and the benchmark don't pay (the review of fix pass 4, I-1 and M-1). Steps too small to
/// split stay on the caller's thread and aren't counted. Any thread.
private final class TinyASRParallelState: @unchecked Sendable {
    let threads: Int
    let parallelism: TinyASRParallelism
    let countsTasks: Bool
    private let lock = NSLock()
    private var steps = 0
    private var running = 0
    private var mostRunning = 0

    init(threads: Int, parallelism: TinyASRParallelism, countsTasks: Bool) {
        self.threads = threads
        self.parallelism = parallelism
        self.countsTasks = countsTasks
    }

    func stepStarted() {
        self.lock.lock()
        self.steps += 1
        self.lock.unlock()
    }

    func taskStarted() {
        self.lock.lock()
        self.running += 1
        self.mostRunning = max(self.mostRunning, self.running)
        self.lock.unlock()
    }

    func taskEnded() {
        self.lock.lock()
        self.running -= 1
        self.lock.unlock()
    }

    var stepCount: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.steps
    }

    var mostTasksAtOnce: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.mostRunning
    }
}

/// The tasks of one capped step, for its workers to take one at a time until none is left: a worker on a fast core takes
/// more of them than one on a slow core (a phone's efficiency core), so the step doesn't wait on a fixed share. An
/// `os_unfair_lock` (held for an increment; steps are 10–35 µs) rather than `NSLock`'s mutex. Any thread.
private final class TinyASRTaskCursor: @unchecked Sendable {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let count: Int
    private var next = 0

    init(count: Int) {
        self.count = count
        self.lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        self.lock.initialize(to: os_unfair_lock())
    }

    deinit {
        self.lock.deinitialize(count: 1)
        self.lock.deallocate()
    }

    func take() -> Int? {
        os_unfair_lock_lock(self.lock)
        defer {
            os_unfair_lock_unlock(self.lock)
        }
        guard self.next < self.count else {
            return nil
        }
        let index = self.next
        self.next += 1
        return index
    }
}

/// A loaded pack and the voice activity model. Several streams can share it, from any threads.
public final class TinyASRModels {
    fileprivate let handle: OpaquePointer
    /// The audio tinyasr processes at a time.
    public let chunkMilliseconds: Int
    /// How many threads tinyasr splits its bigger steps over; 1, only the calling one.
    public let threads: Int
    /// The pack's languages, as its file names them (`tinyasr_lang`, since version 3: "en", "uz-Latn", "uz-Cyrl", ...),
    /// in its order: the library knows none of its own. Codes, not the dictation's labels (`TinyASRLanguageCodes`).
    public let languages: [String]
    private let parallel: TinyASRParallelState?

    /// The steps split over threads so far, by every session and file of these models; 0 on one thread or without
    /// `countsTasks`. Any thread.
    public var parallelSteps: Int {
        return self.parallel?.stepCount ?? 0
    }

    /// The most tasks (capped: workers) of these models seen running at once so far, over all their sessions and files:
    /// capped, at most `threads` a step, but two sessions stepping at once each have theirs; uncapped, up to a step's
    /// whole task count. 0 on one thread or without `countsTasks`. Any thread.
    public var mostTasksAtOnce: Int {
        return self.parallel?.mostTasksAtOnce ?? 0
    }

    /// `asr`: the pack (`.tzf`); `vad`: `silero_vad.onnx`. The bytes are copied. `threads` (more than 1): tinyasr splits
    /// its bigger steps (matrix products, attention heads, a layer's row blocks) into about four tasks a thread, which
    /// run on GCD (`concurrentPerform`, so on the caller's thread and GCD's workers, at the caller's QoS; a thread tinyasr
    /// started itself would run at `default`, as Darwin's pthreads don't inherit it), at most `threads` at once
    /// (`.capped`; the review of the threads change, I1), per step: two sessions stepping at once each run theirs. GCD
    /// still picks the cores. A file is written the same to the bit; a stream's partials can differ, as its re-decodes
    /// are timed by the wall clock (`TinyASRClock`). Set here, once, as tinyasr.h asks: before any session or file of
    /// these models runs. `countsTasks`: tests only (`parallelSteps`, `mostTasksAtOnce`).
    public init(asr: Data, vad: Data, threads: Int = 1, parallelism: TinyASRParallelism = .capped, countsTasks: Bool = false) throws {
        var error = [CChar](repeating: 0, count: 256)
        let errorCount = error.count
        let handle: OpaquePointer? = asr.withUnsafeBytes { asrRaw in
            vad.withUnsafeBytes { vadRaw in
                error.withUnsafeMutableBufferPointer { errorBuffer in
                    tinyasr_load(asrRaw.bindMemory(to: UInt8.self).baseAddress, asrRaw.count, vadRaw.bindMemory(to: UInt8.self).baseAddress, vadRaw.count, errorBuffer.baseAddress, errorCount)
                }
            }
        }
        guard let handle else {
            throw TinyASRError.load(String(cString: error))
        }
        self.handle = handle
        self.chunkMilliseconds = Int(tinyasr_chunk_ms(handle))
        self.languages = (0 ..< tinyasr_lang_count(handle)).compactMap { index in
            tinyasr_lang(handle, index).map { String(cString: $0) }
        }
        let threads = max(1, threads)
        self.threads = threads
        if threads > 1 {
            let parallel = TinyASRParallelState(threads: threads, parallelism: parallelism, countsTasks: countsTasks)
            self.parallel = parallel
            // `user` is the state, which these models keep for as long as tinyasr may call this.
            tinyasr_set_parallel_for(handle, { user, count, task, context in
                guard let task else {
                    return
                }
                guard let user else {
                    // Never (`user` is these models' state), but tinyasr.h asks for every task whatever happens.
                    for index in 0 ..< count {
                        task(context, index)
                    }
                    return
                }
                let parallel = Unmanaged<TinyASRParallelState>.fromOpaque(user).takeUnretainedValue()
                let counts = parallel.countsTasks
                if counts {
                    parallel.stepStarted()
                }
                switch parallel.parallelism {
                case .capped:
                    // tinyasr splits a step into about four tasks a thread (`par.rs`'s `block_rows`), so they balance:
                    // `threads` workers (the caller and GCD's) take them in turn.
                    let cursor = TinyASRTaskCursor(count: count)
                    DispatchQueue.concurrentPerform(iterations: min(count, parallel.threads)) { _ in
                        if counts {
                            parallel.taskStarted()
                        }
                        while let index = cursor.take() {
                            task(context, index)
                        }
                        if counts {
                            parallel.taskEnded()
                        }
                    }
                case .uncapped:
                    // The body before the review, unless counted (less its one uncontended lock a step, the old count).
                    if counts {
                        DispatchQueue.concurrentPerform(iterations: count) { index in
                            parallel.taskStarted()
                            task(context, index)
                            parallel.taskEnded()
                        }
                    } else {
                        DispatchQueue.concurrentPerform(iterations: count) { index in
                            task(context, index)
                        }
                    }
                }
            }, Unmanaged.passUnretained(parallel).toOpaque(), UInt32(threads))
        } else {
            self.parallel = nil
        }
    }

    deinit {
        tinyasr_free(self.handle)
    }

    /// The pack's codes for the dictation's labels (`TinyASRLanguageCodes`), in order; nil when it has none for one of
    /// them. A pack that names no languages takes the labels as they are.
    fileprivate func codes(for labels: [String], preferred: [String: String]) -> [String]? {
        guard !self.languages.isEmpty else {
            return labels
        }
        var codes: [String] = []
        for label in labels {
            guard let code = TinyASRLanguageCodes.code(for: label, in: self.languages, preferred: preferred) else {
                return nil
            }
            codes.append(code)
        }
        return codes
    }
}

/// The clock a stream times its re-decodes by: it re-decodes the open sentence again after twice as much audio as the
/// last re-decode took on this clock, so its partials depend on how fast the device is.
public enum TinyASRClock {
    /// The wall clock (tinyasr's own, `Instant`): the app's.
    case wall
    /// A clock that never moves: re-decodes are paced by the audio alone, so a stream writes the same events however
    /// long decoding takes (tests).
    case frozen
}

/// One live recognition in one or more languages (with several, every full-context pass decodes in each and keeps the
/// surest; that many times the cost). NOT thread-safe: every call on one queue.
public final class TinyASRStream {
    private let models: TinyASRModels
    private let session: OpaquePointer
    /// The languages it may write.
    public let languages: [String]

    /// Starts in `startLanguage`. `languages` are the dictation's labels ("uz"), run in the pack's codes for them
    /// (`TinyASRLanguageCodes`; `preferredCodes`: the person's keyboard's, "uz": "uz-Cyrl"). `beam`: the full-context
    /// passes' beam width (`DictationDeviceCapability.beamWidth`). Nil when the pack has no code for one of them, or
    /// tinyasr doesn't start in one: it ignores codes its pack lacks and falls back to all of its own (writing Spanish
    /// speech in Russian would be the worst result there is).
    public init?(models: TinyASRModels, languages: [String], startLanguage: String, beam: UInt32, clock: TinyASRClock = .wall, preferredCodes: [String: String] = [:]) {
        guard !languages.isEmpty, let codes = models.codes(for: languages, preferred: preferredCodes) else {
            return nil
        }
        let startCode = models.codes(for: [startLanguage], preferred: preferredCodes)?.first ?? codes[0]
        let clockFunction: (@convention(c) () -> Double)?
        switch clock {
        case .wall:
            clockFunction = nil
        case .frozen:
            clockFunction = { 0.0 }
        }
        guard let session = codes.joined(separator: ",").withCString({ joined in
            startCode.withCString { start in
                tinyasr_session_new(models.handle, joined, start, clockFunction, beam)
            }
        }) else {
            return nil
        }
        guard let current = tinyasr_session_lang(session).map({ String(cString: $0) }), codes.contains(current) else {
            tinyasr_session_free(session)
            return nil
        }
        self.models = models
        self.session = session
        self.languages = languages
    }

    /// The language it writes now, as the dictation's label ("uz"): the start one, or the one its last full-context
    /// pass found surest.
    public var currentLanguage: String {
        return TinyASRLanguageCodes.label(of: self.currentCode)
    }

    /// The pack's code it writes in now ("uz-Cyrl").
    public var currentCode: String {
        return tinyasr_session_lang(self.session).map { String(cString: $0) } ?? ""
    }

    deinit {
        tinyasr_session_free(self.session)
    }

    /// Hands tinyasr more audio (16 kHz mono in -1...1); returns its events as JSON (`TinyASREvent.parse`).
    public func push(_ samples: [Float]) -> String {
        guard !samples.isEmpty else {
            return "[]"
        }
        let result = samples.withUnsafeBufferPointer { audio in
            tinyasr_session_push(self.session, audio.baseAddress, audio.count)
        }
        // Valid only until the next call on the session: copied now.
        return result.map { String(cString: $0) } ?? "[]"
    }

    /// No more audio: the last events, as JSON.
    public func finish() -> String {
        return tinyasr_session_finish(self.session).map { String(cString: $0) } ?? "[]"
    }
}

/// A word as `tinyasr_file_next` writes it.
private struct TinyASRFileWord: Decodable {
    let text: String
    let start: Double
    let end: Double
    /// Written without a space before it (Khmer syllables); absent otherwise.
    let join: Bool?
}

/// A recorded file in one or more languages (message transcription, a dictation's last pass): tinyasr's full-context
/// pass, piece by piece. NOT thread-safe: every call on one queue. Keeps its models alive.
public final class TinyASRFile {
    private let models: TinyASRModels
    private let file: OpaquePointer

    /// Nil when tinyasr won't take it (the pack has no code for one of `languages`, the dictation's labels, or doesn't
    /// start in one). `preferredCodes` as for a stream. The samples (16 kHz mono) are copied.
    public init?(models: TinyASRModels, samples: [Float], languages: [String], beam: UInt32, preferredCodes: [String: String] = [:]) {
        guard !languages.isEmpty, let codes = models.codes(for: languages, preferred: preferredCodes) else {
            return nil
        }
        let handle: OpaquePointer? = samples.withUnsafeBufferPointer { audio in
            codes.joined(separator: ",").withCString { joined in
                tinyasr_file_new(models.handle, audio.baseAddress, audio.count, joined, beam)
            }
        }
        guard let handle else {
            return nil
        }
        // tinyasr doesn't refuse a language its pack lacks: it falls back to all of the pack's. Only the ones asked
        // for are wanted (writing Spanish speech in Russian would be the worst result there is).
        guard let language = tinyasr_file_lang(handle).map({ String(cString: $0) }), codes.contains(language) else {
            tinyasr_file_free(handle)
            return nil
        }
        self.models = models
        self.file = handle
    }

    /// The language it writes (with several, the surest so far), as the dictation's label ("uz").
    public var language: String {
        return TinyASRLanguageCodes.label(of: tinyasr_file_lang(self.file).map { String(cString: $0) } ?? "")
    }

    deinit {
        tinyasr_file_free(self.file)
    }

    /// The next piece's final words; nil at the end.
    public func next() -> [TinyASRWord]? {
        // Valid only until the next call on the file: decoded now.
        guard let json = tinyasr_file_next(self.file) else {
            return nil
        }
        let data = Data(String(cString: json).utf8)
        let words = (try? JSONDecoder().decode([TinyASRFileWord].self, from: data)) ?? []
        return words.map { TinyASRWord(text: $0.text, start: $0.start, end: $0.end, joinsPrevious: $0.join ?? false) }
    }

    /// How much of the audio is done, 0...1.
    public var progress: Float {
        return tinyasr_file_progress(self.file)
    }
}
