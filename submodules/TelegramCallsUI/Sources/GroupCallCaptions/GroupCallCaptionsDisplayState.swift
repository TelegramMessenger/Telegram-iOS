import Foundation
import TelegramCore

/// One caption bubble: a sentence of one participant (spec 2026-12-07, the speech guide's §8.4).
struct CaptionBubble: Equatable {
    let id: Int64
    let peerId: EnginePeer.Id
    /// Text tinyasr will not revise.
    var settled: String
    /// The still-unsure tail, shown dimmed.
    var volatile: String
    var isFinished: Bool

    init(id: Int64, peerId: EnginePeer.Id, settled: String, volatile: String, isFinished: Bool) {
        self.id = id
        self.peerId = peerId
        self.settled = settled
        self.volatile = volatile
        self.isFinished = isFinished
    }
}

/// The one line the caption area shows instead of bubbles.
enum CaptionStatus: Equatable {
    /// A speech model downloads before anything can be captioned.
    case downloading(percent: Int?)
    case unavailable
}

/// What the caption area of the group call screen shows (`VideoChatCaptionsComponent`); `.hidden` removes it.
enum CaptionsDisplayState: Equatable {
    case hidden
    case status(CaptionStatus)
    case bubbles([CaptionBubble])
}
