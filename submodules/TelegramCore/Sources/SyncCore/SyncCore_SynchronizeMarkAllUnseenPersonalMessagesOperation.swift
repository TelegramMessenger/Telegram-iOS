import Postbox

/// A mentions "mark all read" of a chat or, with `threadId`, one of its topics. `counterVersion`: the counter key's
/// version the read left (`MessageCounterReadAll.swift`); nil in an entry queued before counters.
public final class SynchronizeMarkAllUnseenPersonalMessagesOperation: PostboxCoding {
    public let threadId: Int64?
    public let maxId: MessageId.Id
    public let counterVersion: Int32?

    public init(threadId: Int64?, maxId: MessageId.Id, counterVersion: Int32?) {
        self.threadId = threadId
        self.maxId = maxId
        self.counterVersion = counterVersion
    }

    public init(decoder: PostboxDecoder) {
        self.threadId = decoder.decodeOptionalInt64ForKey("threadId")
        self.maxId = decoder.decodeInt32ForKey("maxId", orElse: Int32.min + 1)
        self.counterVersion = decoder.decodeOptionalInt32ForKey("counterVersion")
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let threadId = self.threadId {
            encoder.encodeInt64(threadId, forKey: "threadId")
        } else {
            encoder.encodeNil(forKey: "threadId")
        }
        encoder.encodeInt32(self.maxId, forKey: "maxId")
        if let counterVersion = self.counterVersion {
            encoder.encodeInt32(counterVersion, forKey: "counterVersion")
        } else {
            encoder.encodeNil(forKey: "counterVersion")
        }
    }
}

/// A reactions' or poll votes' "mark all read" of a chat or one of its threads; `counterVersion` as the mentions'.
public final class SynchronizeMarkAllUnseenReactionsOperation: PostboxCoding {
    public let threadId: Int64?
    public let maxId: MessageId.Id
    public let counterVersion: Int32?

    public init(threadId: Int64?, maxId: MessageId.Id, counterVersion: Int32? = nil) {
        self.threadId = threadId
        self.maxId = maxId
        self.counterVersion = counterVersion
    }

    public init(decoder: PostboxDecoder) {
        self.threadId = decoder.decodeOptionalInt64ForKey("threadId")
        self.maxId = decoder.decodeInt32ForKey("maxId", orElse: Int32.min + 1)
        self.counterVersion = decoder.decodeOptionalInt32ForKey("counterVersion")
    }

    public func encode(_ encoder: PostboxEncoder) {
        if let threadId = self.threadId {
            encoder.encodeInt64(threadId, forKey: "threadId")
        } else {
            encoder.encodeNil(forKey: "threadId")
        }
        encoder.encodeInt32(self.maxId, forKey: "maxId")
        if let counterVersion = self.counterVersion {
            encoder.encodeInt32(counterVersion, forKey: "counterVersion")
        } else {
            encoder.encodeNil(forKey: "counterVersion")
        }
    }
}
