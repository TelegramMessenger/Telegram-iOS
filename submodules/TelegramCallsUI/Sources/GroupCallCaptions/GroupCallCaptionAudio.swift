import Foundation
import TelegramVoip

/// What the captions use of a call engine's caption tap (`OngoingGroupCallContext`).
protocol GroupCallCaptionAudioContext: AnyObject {
    func setCaptionAudioEnabled(_ enabled: Bool)
    func takeCaptionAudio() -> [UInt32: [Float]]
    func captionAudioStatistics() -> String?
}

extension OngoingGroupCallContext: GroupCallCaptionAudioContext {
}

/// The call's caption tap as the captions see it, whether the call has its engine yet or not (the review of
/// 2026-12-08, I5): the call screen may start captions while the call still joins, before `PresentationGroupCallImpl`
/// makes its engine, and a session reads its drain once. The tap goes on when the engine is attached if captions are
/// on by then, and the drain reads whichever engine is attached. A screen share's audio is nobody's speech: its keys
/// are dropped from the drain (M12), or it would take one of the captions' 4 sessions.
///
/// `attach` and `setEnabled` on the main queue; `drain`, `statistics` and the ignored keys on any queue.
final class GroupCallCaptionAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var context: GroupCallCaptionAudioContext?
    private var isEnabled = false
    private var ignoredKeys = Set<UInt32>()

    init() {
    }

    func attach(_ context: GroupCallCaptionAudioContext) {
        self.lock.lock()
        self.context = context
        let isEnabled = self.isEnabled
        self.lock.unlock()
        if isEnabled {
            context.setCaptionAudioEnabled(true)
        }
    }

    func setEnabled(_ enabled: Bool) {
        self.lock.lock()
        self.isEnabled = enabled
        let context = self.context
        self.lock.unlock()
        context?.setCaptionAudioEnabled(enabled)
    }

    /// The keys to drop, all of them (a join's participant list).
    func setIgnoredKeys(_ keys: Set<UInt32>) {
        self.lock.lock()
        self.ignoredKeys = keys
        self.lock.unlock()
    }

    /// One more key to drop (a participant update's screen share).
    func ignoreKey(_ key: UInt32) {
        self.lock.lock()
        self.ignoredKeys.insert(key)
        self.lock.unlock()
    }

    /// Every speaker's audio since the last drain, by SSRC (0: the user's microphone), 16 kHz; empty without an engine.
    /// Not on the call context's queue.
    func drain() -> [UInt32: [Float]] {
        self.lock.lock()
        let context = self.context
        let ignoredKeys = self.ignoredKeys
        self.lock.unlock()
        guard let context else {
            return [:]
        }
        var audio = context.takeCaptionAudio()
        for key in ignoredKeys {
            audio[key] = nil
        }
        return audio
    }

    /// The tap's counts for the captions' log; nil without an engine.
    func statistics() -> String? {
        self.lock.lock()
        let context = self.context
        self.lock.unlock()
        return context?.captionAudioStatistics()
    }
}
