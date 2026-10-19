import Foundation
import Postbox

public final class TelegramMediaWidget: Media, EngineCustomMedia, Equatable {
    public let id: MediaId? = nil
    public let peerIds: [PeerId] = []
    public let width: Int32
    public let height: Int32
    public let payload: Data

    public init(width: Int32, height: Int32, payload: Data) {
        self.width = width
        self.height = height
        self.payload = payload
    }

    public init(decoder: PostboxDecoder) {
        self.width = decoder.decodeInt32ForKey("w", orElse: 0)
        self.height = decoder.decodeInt32ForKey("h", orElse: 0)
        self.payload = decoder.decodeDataForKey("p") ?? Data()
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.width, forKey: "w")
        encoder.encodeInt32(self.height, forKey: "h")
        encoder.encodeData(self.payload, forKey: "p")
    }

    public static func == (lhs: TelegramMediaWidget, rhs: TelegramMediaWidget) -> Bool {
        return lhs.width == rhs.width && lhs.height == rhs.height && lhs.payload == rhs.payload
    }

    public func isEqual(to other: Media) -> Bool {
        guard let other = other as? TelegramMediaWidget else {
            return false
        }
        return self == other
    }

    public func isSemanticallyEqual(to other: Media) -> Bool {
        return self.isEqual(to: other)
    }
}
