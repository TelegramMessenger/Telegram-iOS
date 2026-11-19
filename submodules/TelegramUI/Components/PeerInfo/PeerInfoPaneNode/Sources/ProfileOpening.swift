import Foundation
import TelegramCore

/// Whether a peer has a profile screen (today's factory opened one): users, secret chats, basic groups and
/// channels. A community has none; its chat opens instead.
public func profilePeerHasInfoScreen(_ peer: EnginePeer) -> Bool {
    switch peer {
    case .user, .secretChat, .legacyGroup, .channel:
        return true
    case .community:
        return false
    }
}

/// Only the latest profile open pushes (the async opening, 2026-11-12). An open waits for the profile's local data, and
/// unlike today's pending push the wait doesn't block touches, so a double tap starts two: each open takes a token, and
/// only the last one's is current.
public struct ProfileLatestOnlyGate {
    private var current: Int = 0

    public init() {
    }

    public mutating func begin() -> Int {
        self.current += 1
        return self.current
    }

    public func isCurrent(_ token: Int) -> Bool {
        return token == self.current
    }
}
