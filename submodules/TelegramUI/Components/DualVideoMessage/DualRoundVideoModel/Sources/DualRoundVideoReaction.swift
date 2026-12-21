import CoreGraphics
import Foundation

/// A reaction in a round video message: shown with a sign while recording (a thumbs-up for the like, a laugh for
/// the laugh), it bursts out of the circle over everything around it, like a premium sticker's effect — live on
/// the camera screen, and again whenever the message's playback passes that moment.
public struct DualRoundVideoReaction: Equatable {
    public enum Kind: String, CaseIterable {
        /// 👍 a thumbs-up.
        case like
        /// 👎 a thumbs-down.
        case dislike
        /// ✌️ two fingers in a V.
        case peace
        /// 🤘 the horns.
        case rock
        /// 👌 thumb and index finger in a ring.
        case ok
        /// 👋 an open hand, fingers spread.
        case wave
        /// 🫶 a heart made with both hands.
        case heartHands
        /// 🙏 palms pressed together.
        case pray
        /// 😂 a big open-mouthed laugh.
        case laugh
        /// 🤯 an amazed "O" mouth: no longer offered, but messages recorded with it are played with it.
        case wow

        /// The signs the recorder looks for and shows, in this order.
        public static let offered: [Kind] = [.like, .dislike, .peace, .rock, .ok, .wave, .heartHands, .pray, .laugh]

        public var emoji: String {
            switch self {
            case .like:
                return "👍"
            case .dislike:
                return "👎"
            case .peace:
                return "✌️"
            case .rock:
                return "🤘"
            case .ok:
                return "👌"
            case .wave:
                return "👋"
            case .heartHands:
                return "🫶"
            case .pray:
                return "🙏"
            case .laugh:
                return "😂"
            case .wow:
                return "🤯"
            }
        }

        /// The Lottie animation in the bundle (Telegram's .tgs: gzipped Lottie JSON) — the emoji's effect from
        /// Telegram's "Emoji Animations" set.
        var resourceName: String {
            switch self {
            case .like:
                return "Like"
            case .dislike:
                return "Dislike"
            case .peace:
                return "Peace"
            case .rock:
                return "Rock"
            case .ok:
                return "Ok"
            case .wave:
                return "Wave"
            case .heartHands:
                return "HeartHands"
            case .pray:
                return "Pray"
            case .laugh:
                return "Laugh"
            case .wow:
                return "Wow"
            }
        }

        /// Where the burst starts in the animation's square canvas (0…1, y down): the effect is placed so this
        /// point is on the hand (or the mouth). Telegram's emoji effects share one layout — the emoji sits right
        /// of the middle and the burst flies off to the left — so the point is the same for all of them.
        public var emitter: CGPoint {
            return CGPoint(x: 0.77, y: 0.47)
        }
    }

    public var kind: Kind
    /// Seconds into the message (host time while it is still being recorded).
    public var time: Double
    /// Where it bursts from: in the circle's square (0…1, y down).
    public var position: CGPoint

    public init(kind: Kind, time: Double, position: CGPoint) {
        self.kind = kind
        self.time = time
        self.position = position
    }
}
