import Foundation

/// The app-wide queue of on-device message transcriptions
/// (`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`, flow step 5), generic over the key
/// (a message id in the app) so it runs in host tests without the app's types:
/// - one job at a time, in request order; a request for a key already queued or running joins it (a video message's
///   bubble has two Transcribe buttons);
/// - the job outlives whoever asked: scrolling away or leaving the chat doesn't stop it;
/// - a dictation comes first: it cancels the running job, which starts over when the dictation ends; nothing starts
///   meanwhile;
/// - a memory warning cancels the running job (its requesters hear `.cancelled`); the queue goes on.
///
/// Confined to `queue`: every method is called on it, and every callback the work makes is brought onto it.
public final class MessageTranscriptionScheduler<Key: Hashable> {
    public enum Outcome: Equatable {
        /// tinyasr wrote it; the text is stored.
        case local
        /// The device doesn't write it; its reason is stored on the message (`failed`). Never the server: with on-device
        /// transcription on, a message is written here or not at all (the user, 2026-11-24).
        case failed
        case cancelled
    }

    /// Starts the work for `key` and returns its cancel. `update` and `completion` may be called on any queue.
    public typealias Work = (_ key: Key, _ update: @escaping (String) -> Void, _ completion: @escaping (MessageTranscriber.Outcome) -> Void) -> () -> Void

    private let queue: DispatchQueue
    private let work: Work
    private let store: (Key, String, [TinyASRWord], Bool) -> Void
    private let failed: (Key, MessageServerReason) -> Void

    private var queued: [Key] = []
    private var listeners: [Key: [(Outcome) -> Void]] = [:]
    public private(set) var runningKey: Key?
    private var runningCancel: (() -> Void)?
    /// Bumped for every run started or abandoned: a run's late callbacks are ignored.
    private var generation = 0
    private var isDictationActive = false

    public var queuedKeys: [Key] {
        return self.queued
    }

    /// `store(key, text, words, isFinal)` keeps the text on the message, with its timed words when final (none for
    /// partial text); `failed(key, reason)` keeps why the device didn't write it, for the bubble to say.
    public init(queue: DispatchQueue, work: @escaping Work, store: @escaping (Key, String, [TinyASRWord], Bool) -> Void, failed: @escaping (Key, MessageServerReason) -> Void) {
        self.queue = queue
        self.work = work
        self.store = store
        self.failed = failed
    }

    /// Starts or joins the transcription of `key`; `outcome` once, when it ends.
    public func request(_ key: Key, outcome: @escaping (Outcome) -> Void) {
        self.listeners[key, default: []].append(outcome)
        if self.runningKey == key || self.queued.contains(key) {
            return
        }
        self.queued.append(key)
        self.startNext()
    }

    public func setDictationActive(_ active: Bool) {
        guard self.isDictationActive != active else {
            return
        }
        self.isDictationActive = active
        if active {
            if let key = self.abandonRunning() {
                // Its requesters keep waiting: it starts over after the dictation, first.
                self.queued.insert(key, at: 0)
            }
        } else {
            self.startNext()
        }
    }

    public func memoryWarning() {
        if let key = self.abandonRunning() {
            self.notify(key, .cancelled)
        }
        self.startNext()
    }

    // MARK: - Private

    private func startNext() {
        guard self.runningKey == nil, !self.isDictationActive, !self.queued.isEmpty else {
            return
        }
        let key = self.queued.removeFirst()
        self.runningKey = key
        self.generation += 1
        let generation = self.generation
        let queue = self.queue
        self.runningCancel = self.work(key, { [weak self] text in
            queue.async {
                guard let self, self.generation == generation, self.runningKey == key else {
                    return
                }
                self.store(key, text, [], false)
            }
        }, { [weak self] outcome in
            queue.async {
                self?.finished(key, generation: generation, outcome: outcome)
            }
        })
    }

    private func finished(_ key: Key, generation: Int, outcome: MessageTranscriber.Outcome) {
        guard self.generation == generation, self.runningKey == key else {
            return
        }
        self.runningKey = nil
        self.runningCancel = nil
        switch outcome {
        case let .transcribed(_, text, words):
            self.store(key, text, words, true)
            self.notify(key, .local)
        case let .server(reason):
            self.failed(key, reason)
            self.notify(key, .failed)
        case .cancelled:
            self.notify(key, .cancelled)
        }
        self.startNext()
    }

    /// Cancels the running job, if any, and forgets it; returns its key.
    private func abandonRunning() -> Key? {
        guard let key = self.runningKey else {
            return nil
        }
        self.generation += 1
        self.runningKey = nil
        let cancel = self.runningCancel
        self.runningCancel = nil
        cancel?()
        return key
    }

    private func notify(_ key: Key, _ outcome: Outcome) {
        let listeners = self.listeners.removeValue(forKey: key) ?? []
        for listener in listeners {
            listener(outcome)
        }
    }
}
