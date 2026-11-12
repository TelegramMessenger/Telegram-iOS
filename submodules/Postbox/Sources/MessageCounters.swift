import Foundation

/// What a counter counts: the messages the server counts as an unseen mention, an unseen reaction or an unseen poll
/// vote. A message may be a member of several kinds; a counter key has exactly one.
public struct MessageCounterKind: OptionSet, Hashable {
    public var rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let mention = MessageCounterKind(rawValue: 1 << 0)
    public static let reaction = MessageCounterKind(rawValue: 1 << 1)
    public static let pollVote = MessageCounterKind(rawValue: 1 << 2)

    public static let all: [MessageCounterKind] = [.mention, .reaction, .pollVote]
}

/// One counter: a chat (`threadId` nil) or one of its threads (a forum topic, a monoforum's saved peer), and one kind.
/// Its message ids are in the seed's `messageCounterNamespace`.
public struct MessageCounterKey: Hashable {
    public let peerId: PeerId
    public let threadId: Int64?
    public let kind: MessageCounterKind

    public init(peerId: PeerId, threadId: Int64?, kind: MessageCounterKind) {
        assert(kind.rawValue.nonzeroBitCount == 1, "a key names exactly one kind")
        self.peerId = peerId
        self.threadId = threadId
        self.kind = kind
    }
}

/// A counter's stats, written in the same transaction as its ids and holes.
/// - `count`: the server's count as maintained; `count >= knownMembers`, and equal when the key has no holes.
/// - `knownMembers`: how many member ids the key holds.
/// - `lowest`: the lowest member id, the jump target; nil without members.
/// - `confirmed`: the count is known to equal the server's at the last check.
public struct MessageCounterStats: Equatable {
    public let count: Int32
    public let knownMembers: Int32
    public let lowest: MessageId.Id?
    public let confirmed: Bool

    public init(count: Int32, knownMembers: Int32, lowest: MessageId.Id?, confirmed: Bool) {
        self.count = count
        self.knownMembers = knownMembers
        self.lowest = lowest
        self.confirmed = confirmed
    }
}
