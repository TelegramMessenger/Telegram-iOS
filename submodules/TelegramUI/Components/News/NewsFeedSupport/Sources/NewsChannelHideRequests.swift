import Foundation
import TelegramCore

/// "Don't show posts from ‹channel›" (`feed.setChannelHidden`): the screen marks the channel in the stored feed at the
/// choice (`ForYouFeedContext.setChannelPostsHidden`), so a relaunch does not bring its posts back. The mark comes off
/// when the server refused every hide of it and took none since its last Unhide (it still sends the channel's posts),
/// and when the channel is shown in News again (the settings sheet's Unhide, taken) with no hide of it out; with one
/// out, that hide's answer decides. Before, one refusal of two hides took off the mark the other's success had made
/// right, and an Unhide left it on, the channel's stored posts gone after a relaunch (the reviews of 2026-12-17).
/// Hiding is idempotent on the server (its notes of 2026-12-05): a second hide fails only as any request can.
///
/// Best effort on order: the screen hears of an Unhide only at its answer, and the hide and Unhide requests are not
/// chained (no dependency tag), so the server may run them in either order and their answers may come in another. An
/// Unhide and a hide of one channel out together (most likely offline) can leave the stored feed keeping or leaving
/// out its posts against what the server ended with.
public struct NewsChannelHideRequests {
    private var inFlight: [EnginePeer.Id: Int] = [:]
    private var taken = Set<EnginePeer.Id>()

    public init() {
    }

    /// A hide went out; its channel is marked.
    public mutating func asked(_ peerId: EnginePeer.Id) {
        self.inFlight[peerId, default: 0] += 1
    }

    /// A hide's answer (`taken`: the server took it): whether the channel's mark comes off now.
    public mutating func answered(_ peerId: EnginePeer.Id, taken: Bool) -> Bool {
        if let count = self.inFlight[peerId] {
            if count <= 1 {
                self.inFlight.removeValue(forKey: peerId)
            } else {
                self.inFlight[peerId] = count - 1
            }
        }
        if taken {
            self.taken.insert(peerId)
            return false
        }
        return self.inFlight[peerId] == nil && !self.taken.contains(peerId)
    }

    /// The channel was shown in News again (the server took the Unhide): whether its mark comes off now. Not while a
    /// hide of it is out: that hide's answer decides (refused, the mark comes off; taken, it stays).
    public mutating func unhidden(_ peerId: EnginePeer.Id) -> Bool {
        self.taken.remove(peerId)
        return self.inFlight[peerId] == nil
    }
}
