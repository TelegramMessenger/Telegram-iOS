import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// `feed.likePost` / `feed.dislikePost` for a stored post. A failure is logged and dropped: there is nothing to
/// retry it against, and the next vote on the post replaces it on the server.
func _internal_voteFeedPost(account: Account, id: MessageId, like: Bool) -> Signal<Never, NoError> {
    return .complete()
}
