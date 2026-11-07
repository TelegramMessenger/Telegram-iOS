import Foundation
import TelegramCore

/// The media a message's push notification attaches, drawn in the clear by the system.
///
/// `payloadMedia` is the server's `attachb64`, `message` the stored message once the poll has read it (nil when it
/// has not, e.g. the poll gave up). A photo or video does not say whether it was sent under a spoiler, its message does,
/// so a stored message that hides its media outside the bubble (a spoiler, a timer, paid media) attaches nothing, not
/// even the payload's media (bugs.telegram.org/c/37234). Without a stored message only the payload's media is known.
func notificationMediaAttachment(payloadMedia: EngineRawMedia?, message: EngineRawMessage?) -> EngineRawMedia? {
    guard let message else {
        return payloadMedia
    }
    if message.mediaPreviewVisibility != .visible {
        return nil
    }
    return payloadMedia ?? message.media.first
}
