import Foundation
import Postbox

/// A sent message's Cloud id, kept on its sending copy while the chat's history is behind the send (the no-hidden-gap
/// design's R6): the copy keeps its place, delivered, until the messages before it are, and then takes the id
/// (`applyDeferredCloudIds`). Its message carries `LocalMessageTags.DeferredCloudId` too, by which it is found.
public final class DeferredCloudIdMessageAttribute: MessageAttribute {
    /// The Cloud id the server gave the message.
    public let id: MessageId.Id
    /// The pts the chat's state must reach first, the one before the send's update (the channel's for a channel, the
    /// account's otherwise); nil when the send's answer had none.
    public let pts: Int32?

    public init(id: MessageId.Id, pts: Int32?) {
        self.id = id
        self.pts = pts
    }

    required public init(decoder: PostboxDecoder) {
        self.id = decoder.decodeInt32ForKey("i", orElse: 0)
        self.pts = decoder.decodeOptionalInt32ForKey("p")
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.id, forKey: "i")
        if let pts = self.pts {
            encoder.encodeInt32(pts, forKey: "p")
        } else {
            encoder.encodeNil(forKey: "p")
        }
    }
}
