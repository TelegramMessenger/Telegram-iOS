import Foundation

/// A received read checkpoint, or the last online time actually disclosed to this
/// client. An observation timestamp is never presented as a precise hidden read date.
public struct AyuGramObservationRecord: Codable, Equatable {
    public let id: String
    public let peerId: Int64
    public let title: String
    public let kind: String
    public let messageId: Int32
    public let timestamp: Int32
    public let observedAt: Int32
    public let approximate: Bool

    public init(peerId: Int64, title: String, kind: String, messageId: Int32 = 0, timestamp: Int32, observedAt: Int32, approximate: Bool) {
        self.id = UUID().uuidString
        self.peerId = peerId
        self.title = String(title.prefix(256))
        self.kind = kind
        self.messageId = messageId
        self.timestamp = timestamp
        self.observedAt = observedAt
        self.approximate = approximate
    }
}

struct AyuGramObservationState: Codable, Equatable {
    static let limit = 2000
    var records: [AyuGramObservationRecord] = []

    mutating func append(_ value: AyuGramObservationRecord) {
        if let previous = records.last(where: { $0.peerId == value.peerId && $0.kind == value.kind }) {
            if value.kind == "read" && value.messageId <= previous.messageId { return }
            if value.kind == "online" && value.timestamp <= previous.timestamp { return }
        }
        // Online is a latest-known value, not a continuous activity log.
        if value.kind == "online" { records.removeAll { $0.peerId == value.peerId && $0.kind == value.kind } }
        records.append(value)
        if records.count > Self.limit { records.removeFirst(records.count - Self.limit) }
    }
}

struct AyuGramDataExport: Codable {
    let formatVersion: Int
    let exportedAt: Int64
    let messages: [AyuGramArchiveRecord]
    let observations: [AyuGramObservationRecord]
    let attachments: [AyuGramSavedAttachment]
}
