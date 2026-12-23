import Foundation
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

/// News' actions, handed to the engine's event reporter (which batches, persists and retries them). One timed action
/// at a time (`EngineFeedTimedAction`): a link, Instant View, the media viewer, from the tap until News is back; the next
/// action ends it.
final class NewsFeedEvents {
    private let engine: TelegramEngine
    private var timed: EngineFeedTimedAction?

    init(engine: TelegramEngine) {
        self.engine = engine
    }

    /// An action that has no duration.
    func report(_ action: NewsFeedAction) {
        self.end()
        self.engine.feed.reportEvent(peerId: action.peerId, messageId: action.messageId, action: action.action, surface: action.surface, attribution: action.attribution, eventTime: action.eventTime)
    }

    /// An action timed until News is back.
    func beginTimed(_ action: NewsFeedAction) {
        self.end()
        self.timed = self.engine.feed.reportTimedEvent(peerId: action.peerId, messageId: action.messageId, action: action.action, surface: action.surface, attribution: action.attribution, eventTime: action.eventTime)
    }

    /// Something came over News: the timed action's measure runs.
    func cover() {
        self.timed?.cover()
    }

    /// News is back from under it: a measured timed action is sent.
    func uncover() {
        self.timed?.uncover()
    }

    /// The user is back in News without a cover closing (a drag, leaving the tab): the timed action is sent, untimed if
    /// nothing covered News.
    func end() {
        self.timed?.end()
        self.timed = nil
    }
}
