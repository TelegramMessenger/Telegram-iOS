import Foundation

/// Text snapshots, stored per account in Postbox. Media files are not archived.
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

    public init(peerId: Int64, messageId: Int32, timestamp: Int32, capturedAt: Int32, chatTitle: String, author: String, text: String, kind: Kind) {
        self.id = UUID().uuidString
        self.peerId = peerId
        self.messageId = messageId
        self.timestamp = timestamp
        self.capturedAt = capturedAt
        self.chatTitle = String(chatTitle.prefix(256))
        self.author = String(author.prefix(256))
        self.text = String(text.prefix(16384))
        self.kind = kind
    }
}

struct AyuGramArchiveState: Codable, Equatable {
    static let limit = 500
    var records: [AyuGramArchiveRecord] = []

    mutating func append(_ record: AyuGramArchiveRecord) {
        // Duplicate deliveries do not consume the archive's capacity. A later
        // edit back to an older text is still a distinct version.
        if let last = records.last(where: { $0.peerId == record.peerId && $0.messageId == record.messageId }),
           last.kind == record.kind && last.text == record.text {
            return
        }
        records.append(record)
        if records.count > Self.limit {
            records.removeFirst(records.count - Self.limit)
        }
    }
}
