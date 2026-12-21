import Foundation
import TelegramCore
import TelegramUIPreferences

/// Each speaker's caption language from before, by who they are (the user, 2026-12-10: "not remembered per user"):
/// what a session's engine reads at a speaker's open and steps (`CallCaptionsEngine.Configuration.rememberedLanguage`,
/// on its queue), and what it found (`languageFound`). Who a key is is known on the main queue only (the call's
/// `captionSpeaker`), so it is looked up there and kept for the session; a key the call doesn't know yet is asked again
/// no sooner than a second later. The languages are read from the account's preferences when a session starts and
/// written there as they are found, so the next session (captions stop whenever the call screen hides) and the next
/// call start in them.
final class GroupCallCaptionLanguageMemory: @unchecked Sendable {
    struct Environment {
        /// Main queue: who a key is (nil: not known yet, or a screen share).
        var speaker: (UInt32) -> EnginePeer.Id?
        /// Main queue: keeps a peer's language for the next sessions and calls.
        var persist: (EnginePeer.Id, String) -> Void
        /// Runs `f` on the main queue.
        var onMain: (@escaping () -> Void) -> Void
        var now: () -> Double
    }

    static let retrySeconds = 1.0

    private let environment: Environment
    private let lock = NSLock()
    // Under the lock.
    private var languages: [EnginePeer.Id: String] = [:]
    private var peers: [UInt32: EnginePeer.Id] = [:]
    private var askedAt: [UInt32: Double] = [:]

    init(stored: CallCaptionLanguages, environment: Environment) {
        self.environment = environment
        for entry in stored.entries {
            self.languages[EnginePeer.Id(entry.peerId)] = entry.language
        }
    }

    /// Any queue: the key's language from before; nil when there is none or who they are isn't known yet (then asked on
    /// the main queue).
    func language(of key: UInt32) -> String? {
        self.lock.lock()
        if let peerId = self.peers[key] {
            let language = self.languages[peerId]
            self.lock.unlock()
            return language
        }
        let now = self.environment.now()
        if let askedAt = self.askedAt[key], now - askedAt < GroupCallCaptionLanguageMemory.retrySeconds {
            self.lock.unlock()
            return nil
        }
        self.askedAt[key] = now
        self.lock.unlock()
        self.environment.onMain { [weak self] in
            _ = self?.peer(of: key)
        }
        return nil
    }

    /// Any queue: tinylid found `language` for `key`. Kept for who they are, and written when it changed; a key nobody is
    /// writes nothing.
    func found(_ language: String, key: UInt32) {
        self.environment.onMain { [weak self] in
            guard let self, let peerId = self.peer(of: key) else {
                return
            }
            self.lock.lock()
            let changed = self.languages[peerId] != language
            self.languages[peerId] = language
            self.lock.unlock()
            if changed {
                self.environment.persist(peerId, language)
            }
        }
    }

    /// Main queue.
    private func peer(of key: UInt32) -> EnginePeer.Id? {
        self.lock.lock()
        if let peerId = self.peers[key] {
            self.lock.unlock()
            return peerId
        }
        self.lock.unlock()
        guard let peerId = self.environment.speaker(key) else {
            return nil
        }
        self.lock.lock()
        self.peers[key] = peerId
        self.lock.unlock()
        return peerId
    }
}
