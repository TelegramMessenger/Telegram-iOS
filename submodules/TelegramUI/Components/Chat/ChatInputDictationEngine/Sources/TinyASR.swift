import Foundation
import TinyASR

/// What this build's tinyasr knows (`third-party/tinyasr`, its `Lang`).
public enum TinyASRLibrary {
    /// Its languages: a pack the server lists for any other is ignored (this tinyasr couldn't read it).
    public static let languages: Set<String> = ["en", "ru", "uk", "es", "it", "pt", "uz", "fa", "km"]

    /// The library's version (its API and the model files it reads, `tinyasr_version()`): what the app asks the server's
    /// list for, so it is only offered files this build can read.
    public static let version: UInt32 = tinyasr_version()
}

/// A tinyasr model pack, as the server lists it (`messages.getTranscriptionModels`): `languages` are its record's, the
/// line's own languages (English is listed only by en-ru-uk, though every pack writes it), and the caller picks the
/// pack for a language from those. `name` ("en-ru-uk", the file's name without ".tzf") is for logs.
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

/// Counts one models object's parallel steps: how a test sees that they went through GCD, not only that the text is the
/// same (steps too small to split stay on the caller's thread).
private final class TinyASRParallelSteps: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func add() {
        self.lock.lock()
        self.value += 1
        self.lock.unlock()
    }

    var count: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.value
    }
}

/// A loaded pack and the voice activity model. Several streams can share it, from any threads.
public final class TinyASRModels {
    fileprivate let handle: OpaquePointer
    /// The audio tinyasr processes at a time.
    public let chunkMilliseconds: Int
    /// How many threads tinyasr splits its bigger steps over; 1, only the calling one.
    public let threads: Int
    private let steps: TinyASRParallelSteps?

    /// The steps split over threads so far, by every session and file of these models (0 on one thread). Any thread.
    public var parallelSteps: Int {
        return self.steps?.count ?? 0
    }

    /// `asr`: the pack (`.tzf`); `vad`: `silero_vad.onnx`. The bytes are copied. `threads` (more than 1): tinyasr's
    /// bigger steps (matrix products, attention heads, a layer's row blocks) run as that many tasks on GCD
    /// (`concurrentPerform`, so on the caller's thread and GCD's workers, at the caller's QoS; a thread tinyasr started
    /// itself would run at `default`, as Darwin's pthreads don't inherit it), with the same results to the bit. Set
    /// here, once, as tinyasr.h asks: before any session or file of these models runs.
    public init(asr: Data, vad: Data, threads: Int = 1) throws {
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
        let threads = max(1, threads)
        self.threads = threads
        if threads > 1 {
            let steps = TinyASRParallelSteps()
            self.steps = steps
            // `user` is the counter, which these models keep for as long as tinyasr may call this.
            tinyasr_set_parallel_for(handle, { user, count, task, context in
                guard let task else {
                    return
                }
                if let user {
                    Unmanaged<TinyASRParallelSteps>.fromOpaque(user).takeUnretainedValue().add()
                }
                DispatchQueue.concurrentPerform(iterations: count) { index in
                    task(context, index)
                }
            }, Unmanaged.passUnretained(steps).toOpaque(), UInt32(threads))
        } else {
            self.steps = nil
        }
    }

    deinit {
        tinyasr_free(self.handle)
    }
}

/// One live recognition in one or more languages (with several, every full-context pass decodes in each and keeps the
/// surest; that many times the cost). NOT thread-safe: every call on one queue.
public final class TinyASRStream {
    private let models: TinyASRModels
    private let session: OpaquePointer
    /// The languages it may write.
    public let languages: [String]

    /// Starts in `startLanguage`. `beam`: the full-context passes' beam width (`DictationDeviceCapability.beamWidth`).
    /// Nil when tinyasr doesn't start in one of `languages`: it falls back to the pack's own languages otherwise
    /// (writing Spanish speech in Russian would be the worst result there is).
    public init?(models: TinyASRModels, languages: [String], startLanguage: String, beam: UInt32) {
        guard !languages.isEmpty else {
            return nil
        }
        guard let session = languages.joined(separator: ",").withCString({ codes in
            startLanguage.withCString { start in
                tinyasr_session_new(models.handle, codes, start, nil, beam)
            }
        }) else {
            return nil
        }
        guard let current = tinyasr_session_lang(session).map({ String(cString: $0) }), languages.contains(current) else {
            tinyasr_session_free(session)
            return nil
        }
        self.models = models
        self.session = session
        self.languages = languages
    }

    /// The language it writes now: the start one, or the one its last full-context pass found surest.
    public var currentLanguage: String {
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

    /// Nil when tinyasr won't take it (none of `languages` is the pack's). The samples (16 kHz mono) are copied.
    public init?(models: TinyASRModels, samples: [Float], languages: [String], beam: UInt32) {
        guard !languages.isEmpty else {
            return nil
        }
        let handle: OpaquePointer? = samples.withUnsafeBufferPointer { audio in
            languages.joined(separator: ",").withCString { codes in
                tinyasr_file_new(models.handle, audio.baseAddress, audio.count, codes, beam)
            }
        }
        guard let handle else {
            return nil
        }
        // tinyasr doesn't refuse a language its pack lacks: it falls back to all of the pack's. Only the ones asked
        // for are wanted (writing Spanish speech in Russian would be the worst result there is).
        guard let language = tinyasr_file_lang(handle).map({ String(cString: $0) }), languages.contains(language) else {
            tinyasr_file_free(handle)
            return nil
        }
        self.models = models
        self.file = handle
    }

    /// The language it writes (with several, the surest so far).
    public var language: String {
        return tinyasr_file_lang(self.file).map { String(cString: $0) } ?? ""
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
