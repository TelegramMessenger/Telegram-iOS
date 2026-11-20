import Foundation

/// An answer that may never come: Apple's SpeechAnalyzer calls outside the stop's pass (the review of "Force
/// SpeechAnalyzer", I3: what it serves, read at a dictation's start and for a message), which are given up on after a
/// time limit, the work then going on as with the flag off. Values only.
public enum DictationDeadline {
    public enum Answer<T> {
        case answered(T)
        case timedOut
        case cancelled
    }

    /// `completion` once, on `queue`: with `work`'s answer, or nil after `timeout` seconds without one. A later answer
    /// is dropped. `work` may answer on any queue (or never).
    public static func first<T>(timeout: Double, queue: DispatchQueue, work: (@escaping (T) -> Void) -> Void, completion: @escaping (T?) -> Void) {
        let state = DictationDeadlineState()
        work { value in
            guard state.end() else {
                return
            }
            queue.async {
                completion(value)
            }
        }
        queue.asyncAfter(deadline: .now() + timeout) {
            guard state.end() else {
                return
            }
            completion(nil)
        }
    }

    /// Blocking: `work`'s answer, or `timedOut` after `timeout` seconds, or `cancelled` as soon as `isCancelled` reads
    /// true (polled every 0.1 s). A later answer is dropped. Never call it on the queue `work` answers on.
    public static func wait<T>(timeout: Double, isCancelled: () -> Bool, work: (@escaping (T) -> Void) -> Void) -> Answer<T> {
        let box = DictationDeadlineBox<T>()
        let semaphore = DispatchSemaphore(value: 0)
        work { value in
            box.set(value)
            semaphore.signal()
        }
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while true {
            if isCancelled() {
                return .cancelled
            }
            let left = deadline - CFAbsoluteTimeGetCurrent()
            if left <= 0.0 {
                return box.get().map { .answered($0) } ?? .timedOut
            }
            if semaphore.wait(timeout: .now() + min(0.1, left)) == .success, let value = box.get() {
                return .answered(value)
            }
        }
    }
}

/// Ends once, from any queue.
private final class DictationDeadlineState: @unchecked Sendable {
    private let lock = NSLock()
    private var isEnded = false

    /// Whether this call ended it.
    func end() -> Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        if self.isEnded {
            return false
        }
        self.isEnded = true
        return true
    }
}

private final class DictationDeadlineBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T?

    func set(_ value: T) {
        self.lock.lock()
        if self.value == nil {
            self.value = value
        }
        self.lock.unlock()
    }

    func get() -> T? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.value
    }
}
