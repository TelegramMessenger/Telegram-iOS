import Foundation
import SwiftSignalKit
import TelegramCore
import ChatInputDictationEngine

/// A running captions session, as the controller sees it.
protocol GroupCallCaptionsSessionHandle: AnyObject {
    func start()
    func stop()
}

/// Decides when one group call's captions run and what the caption area shows (spec 2026-12-07, the speech guide's
/// §8.4): a session only while captions are on, the call screen is visible and the app is active; its captions as
/// bubbles of their speakers, the newest 3, a finished one leaving 5 s after its last update. Main queue only; every
/// `Environment` callback is expected there too.
final class GroupCallCaptionsController {
    struct Environment {
        /// Starts a session: its captions and status come through the callbacks, on the main queue.
        var start: (_ update: @escaping ([CallCaption]) -> Void, _ status: @escaping (CallCaptionsEngine.Status) -> Void) -> GroupCallCaptionsSessionHandle?
        /// Who a caption's key is: the speaker's peer, or nil (a screen share, someone not known yet).
        var speaker: (UInt32) -> EnginePeer.Id?
        var now: () -> Double
        var after: (_ delay: Double, _ f: @escaping () -> Void) -> Void
        /// Remembers the on/off for the next calls.
        var persist: (Bool) -> Void
        var log: (String) -> Void
    }

    static let maximumBubbles = 3
    /// How long a finished caption stays.
    static let lingerSeconds = 5.0

    private let environment: Environment
    private let stateUpdated: () -> Void

    private(set) var displayState: CaptionsDisplayState = .hidden
    private(set) var isEnabled: Bool

    private var isScreenVisible = false
    /// The app is in the foreground: a locked phone or a backgrounded app keeps the call screen "visible".
    private var isAppActive = true

    private var session: GroupCallCaptionsSessionHandle?
    private var sessionToken = 0
    private var captions: [CallCaption] = []
    private var status: CallCaptionsEngine.Status?

    init(environment: Environment, isEnabled: Bool, stateUpdated: @escaping () -> Void) {
        self.environment = environment
        self.isEnabled = isEnabled
        self.stateUpdated = stateUpdated
        self.refresh()
    }

    deinit {
        self.session?.stop()
    }

    func setEnabled(_ value: Bool) {
        if self.isEnabled == value {
            return
        }
        self.isEnabled = value
        self.environment.persist(value)
        self.refresh()
    }

    func setIsScreenVisible(_ value: Bool) {
        if self.isScreenVisible == value {
            return
        }
        self.isScreenVisible = value
        self.refresh()
    }

    func setIsAppActive(_ value: Bool) {
        if self.isAppActive == value {
            return
        }
        self.isAppActive = value
        self.refresh()
    }

    private var shouldRun: Bool {
        return self.isEnabled && self.isScreenVisible && self.isAppActive
    }

    private func refresh() {
        if self.shouldRun {
            if self.session == nil {
                self.sessionToken += 1
                let token = self.sessionToken
                self.captions = []
                self.status = nil
                self.session = self.environment.start({ [weak self] captions in
                    guard let self, self.sessionToken == token else {
                        return
                    }
                    self.captions = captions
                    self.updateDisplayState()
                }, { [weak self] status in
                    guard let self, self.sessionToken == token else {
                        return
                    }
                    self.status = status
                    self.updateDisplayState()
                })
                self.session?.start()
                self.environment.log("captions: session started")
            }
        } else if let session = self.session {
            self.session = nil
            self.sessionToken += 1
            session.stop()
            self.captions = []
            self.status = nil
            self.environment.log("captions: session stopped")
        }
        self.updateDisplayState()
    }

    private func updateDisplayState() {
        let state: CaptionsDisplayState
        if !self.shouldRun {
            state = .hidden
        } else {
            let now = self.environment.now()
            var bubbles: [CaptionBubble] = []
            var nextExpiry: Double?
            for caption in self.captions {
                guard let peerId = self.environment.speaker(caption.key) else {
                    continue
                }
                if caption.isFinished {
                    let expiry = caption.lastUpdate + GroupCallCaptionsController.lingerSeconds
                    if expiry <= now {
                        continue
                    }
                    nextExpiry = min(nextExpiry ?? expiry, expiry)
                }
                bubbles.append(CaptionBubble(id: caption.id, peerId: peerId, settled: caption.finalized, volatile: caption.volatile, isFinished: caption.isFinished))
            }
            if bubbles.count > GroupCallCaptionsController.maximumBubbles {
                bubbles = Array(bubbles.suffix(GroupCallCaptionsController.maximumBubbles))
            }
            if let nextExpiry {
                let token = self.sessionToken
                self.environment.after(max(0.0, nextExpiry - now)) { [weak self] in
                    guard let self, self.sessionToken == token else {
                        return
                    }
                    self.updateDisplayState()
                }
            }
            if !bubbles.isEmpty {
                state = .bubbles(bubbles)
            } else if case let .downloading(percent)? = self.status {
                state = .status(.downloading(percent: percent))
            } else if case .unavailable? = self.status {
                state = .status(.unavailable)
            } else {
                state = .bubbles([])
            }
        }
        if self.displayState != state {
            self.displayState = state
            self.stateUpdated()
        }
    }
}
