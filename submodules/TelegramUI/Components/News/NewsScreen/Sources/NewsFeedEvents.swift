import Foundation
import QuartzCore
import TelegramCore

/// An action on a News post, for `messages.reportFeedEvents`.
struct NewsFeedAction {
    let peerId: EnginePeer.Id
    let messageId: Int32
    let action: EngineFeedAction
    let surface: EngineFeedSurface
    let attribution: EngineFeedAttribution?
    /// When it happened, by the device's clock.
    let eventTime: Int32
}

/// News' actions, handed to the engine's event reporter (which batches, persists and retries them).
///
/// An action timed until the user is back (a link, Instant View, the media viewer: `beginTimed`) waits for that, and
/// is then reported with its `duration_ms`. Back is News appearing again, the app returning to the foreground while News
/// shows, a drag of a News list, the media viewer closing, or the next action, whichever comes first (`endTimed`). A
/// timed action still waiting when the app is killed is lost.
final class NewsFeedEvents {
    private let engine: TelegramEngine
    private var timed: (action: NewsFeedAction, start: Double, token: Int)?
    private var nextToken = 0

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    /// An action that has no duration. A timed one still waiting ends here.
    func report(_ action: NewsFeedAction) {
        self.endTimed()
        self.send(action, durationMs: nil)
    }

    /// An action whose duration runs until the user is back; a timed one still waiting ends here. The token ends only
    /// this one (`endTimed(token:)`).
    @discardableResult
    func beginTimed(_ action: NewsFeedAction) -> Int {
        self.endTimed()
        self.nextToken += 1
        self.timed = (action, CACurrentMediaTime(), self.nextToken)
        return self.nextToken
    }

    /// The user is back: the waiting action is reported, with its duration unless `measured` is false. With a token,
    /// only that action.
    func endTimed(token: Int? = nil, measured: Bool = true) {
        guard let timed = self.timed, token == nil || token == timed.token else {
            return
        }
        self.timed = nil
        let durationMs: Int32? = measured ? Int32(clamping: Int64(max(0.0, CACurrentMediaTime() - timed.start) * 1000.0)) : nil
        self.send(timed.action, durationMs: durationMs)
    }

    private func send(_ action: NewsFeedAction, durationMs: Int32?) {
        self.engine.feed.reportEvent(peerId: action.peerId, messageId: action.messageId, action: action.action, surface: action.surface, attribution: action.attribution, durationMs: durationMs, eventTime: action.eventTime)
    }
}
