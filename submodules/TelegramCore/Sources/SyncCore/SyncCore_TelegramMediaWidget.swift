import Foundation
import Postbox
import MtProtoKit

public final class TelegramMediaWidget: Media, EngineCustomMedia, Equatable {
    public let width: Int32
    public let height: Int32
    public let payload: Data
    public let flags: Int32
    public let publicData: Data?
    public let chatData: Data?
    public let widgetId: Int64?

    public var isCopy: Bool { flags & (1 << 0) != 0 }
    public var canQuery: Bool { flags & (1 << 1) != 0 }
    public var backgroundQuery: Bool { flags & (1 << 2) != 0 }

    public func withUpdatedData(publicData: Data?, chatData: Data?) -> TelegramMediaWidget {
        return TelegramMediaWidget(width: width, height: height, payload: payload, flags: flags, publicData: publicData ?? self.publicData, chatData: chatData ?? self.chatData, widgetId: widgetId)
    }

    public let peerIds: [PeerId] = []

    public var id: MediaId? {
        return nil
    }

    public init(width: Int32, height: Int32, payload: Data, flags: Int32 = 0, publicData: Data? = nil, chatData: Data? = nil, widgetId: Int64? = nil) {
        self.width = width
        self.height = height
        self.payload = payload
        self.flags = flags
        self.publicData = publicData
        self.chatData = chatData
        self.widgetId = widgetId
    }

    public convenience init?(html: String, width: Int32, height: Int32) {
        guard let payload = MTGzip.compress(Data(html.utf8)) else {
            return nil
        }
        self.init(width: width, height: height, payload: payload)
    }

    public init(decoder: PostboxDecoder) {
        self.flags = decoder.decodeInt32ForKey("f", orElse: 0)
        self.publicData = decoder.decodeDataForKey("pd")
        self.chatData = decoder.decodeDataForKey("cd")
        self.widgetId = decoder.decodeOptionalInt64ForKey("wi")
        self.width = decoder.decodeInt32ForKey("w", orElse: 0)
        self.height = decoder.decodeInt32ForKey("h", orElse: 0)
        self.payload = decoder.decodeDataForKey("p") ?? Data()
    }

    public func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.width, forKey: "w")
        encoder.encodeInt32(self.height, forKey: "h")
        encoder.encodeData(self.payload, forKey: "p")
        encoder.encodeInt32(flags, forKey: "f")
        if let publicData { encoder.encodeData(publicData, forKey: "pd") } else { encoder.encodeNil(forKey: "pd") }
        if let chatData { encoder.encodeData(chatData, forKey: "cd") } else { encoder.encodeNil(forKey: "cd") }
        if let widgetId { encoder.encodeInt64(widgetId, forKey: "wi") } else { encoder.encodeNil(forKey: "wi") }
    }

    public func html() -> String? {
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
        return self.width == other.width && self.height == other.height && self.payload == other.payload && flags == other.flags && publicData == other.publicData && chatData == other.chatData && widgetId == other.widgetId
    }

    public func isSemanticallyEqual(to other: Media) -> Bool {
        return self.isEqual(to: other)
    }
}
