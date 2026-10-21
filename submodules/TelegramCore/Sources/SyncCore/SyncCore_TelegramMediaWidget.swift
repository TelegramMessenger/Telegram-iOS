import Foundation
import Postbox
import MtProtoKit

public final class TelegramMediaWidget: Media, EngineCustomMedia, Equatable {
    public let width: Int32
    public let height: Int32
    public let payload: Data

    public let peerIds: [PeerId] = []

    public var id: MediaId? {
        return nil
    }

    public init(width: Int32, height: Int32, payload: Data) {
        self.width = width
        self.height = height
        self.payload = payload
    }

    public convenience init?(html: String, width: Int32, height: Int32) {
        guard let payload = MTGzip.compress(Data(html.utf8)) else {
            return nil
        }
        self.init(width: width, height: height, payload: payload)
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

    public func html() -> String? {
        guard self.payload.count >= 2, self.payload[self.payload.startIndex] == 0x1f, self.payload[self.payload.startIndex + 1] == 0x8b else {
            return nil
        }
        guard let data = MTGzip.decompress(self.payload) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func ==(lhs: TelegramMediaWidget, rhs: TelegramMediaWidget) -> Bool {
        return lhs.isEqual(to: rhs)
    }

    public func isEqual(to other: Media) -> Bool {
        guard let other = other as? TelegramMediaWidget else {
            return false
        }
        return self.width == other.width && self.height == other.height && self.payload == other.payload
    }

    public func isSemanticallyEqual(to other: Media) -> Bool {
        return self.isEqual(to: other)
    }
}
