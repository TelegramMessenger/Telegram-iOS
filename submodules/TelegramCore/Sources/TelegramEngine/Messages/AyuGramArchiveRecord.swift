import Foundation

/// Message snapshots, stored per account in Postbox. Saved media lives in a separate folder.
public struct AyuGramArchiveRecord: Codable, Equatable {
    public enum Kind: String, Codable {
        case deleted
        case edited
    }

    public let id: String
    public let peerId: Int64
    public let messageId: Int32
    public let timestamp: Int32
    public let capturedAt: Int32
    public let chatTitle: String
    public let author: String
    public let text: String
    public let kind: Kind
    public let savedAttachmentNames: [String]

    private enum CodingKeys: String, CodingKey {
        case id, peerId, messageId, timestamp, capturedAt, chatTitle, author, text, kind, savedAttachmentNames
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.peerId = try container.decode(Int64.self, forKey: .peerId)
        self.messageId = try container.decode(Int32.self, forKey: .messageId)
        self.timestamp = try container.decode(Int32.self, forKey: .timestamp)
        self.capturedAt = try container.decode(Int32.self, forKey: .capturedAt)
        self.chatTitle = try container.decode(String.self, forKey: .chatTitle)
        self.author = try container.decode(String.self, forKey: .author)
        self.text = try container.decode(String.self, forKey: .text)
        let rawKind = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: rawKind) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown AyuGram archive kind")
        }
        self.kind = kind
        self.savedAttachmentNames = try container.decodeIfPresent([String].self, forKey: .savedAttachmentNames) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.id, forKey: .id)
        try container.encode(self.peerId, forKey: .peerId)
        try container.encode(self.messageId, forKey: .messageId)
        try container.encode(self.timestamp, forKey: .timestamp)
        try container.encode(self.capturedAt, forKey: .capturedAt)
        try container.encode(self.chatTitle, forKey: .chatTitle)
        try container.encode(self.author, forKey: .author)
        try container.encode(self.text, forKey: .text)
        // Postbox does not support the single-value container used by a raw-value
        // enum's synthesized Codable. Store its string through the keyed overload.
        try container.encode(self.kind.rawValue, forKey: .kind)
        try container.encode(self.savedAttachmentNames, forKey: .savedAttachmentNames)
    }

    public init(peerId: Int64, messageId: Int32, timestamp: Int32, capturedAt: Int32, chatTitle: String, author: String, text: String, kind: Kind, savedAttachmentNames: [String] = []) {
        self.id = UUID().uuidString
        self.peerId = peerId
        self.messageId = messageId
        self.timestamp = timestamp
        self.capturedAt = capturedAt
        self.chatTitle = String(chatTitle.prefix(256))
        self.author = String(author.prefix(256))
        self.text = String(text.prefix(16384))
        self.kind = kind
        self.savedAttachmentNames = savedAttachmentNames
    }
}

struct AyuGramArchiveState: Codable, Equatable {
    static let limit = 500
    var records: [AyuGramArchiveRecord] = []

    mutating func append(_ record: AyuGramArchiveRecord) {
        // Duplicate deliveries do not consume the archive's capacity. A later
        // edit back to an older text is still a distinct version.
        if let last = records.last(where: { $0.peerId == record.peerId && $0.messageId == record.messageId }),
           last.kind == record.kind && last.text == record.text && last.savedAttachmentNames == record.savedAttachmentNames {
            return
        }
        records.append(record)
        if records.count > Self.limit {
            records.removeFirst(records.count - Self.limit)
        }
    }
}
