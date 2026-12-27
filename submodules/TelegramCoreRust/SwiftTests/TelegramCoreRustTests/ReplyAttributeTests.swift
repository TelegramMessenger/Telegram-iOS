import Postbox
import XCTest
@testable import TelegramCore

final class ReplyAttributeTests: XCTestCase {
    private struct StoryWire: Codable {
        let p: Int64
        let i: Int32
    }

    private let author = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
    private let bot = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_007_199_254_740_993))
    private let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(21))
    private let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(17))

    private func encoder(_ attribute: MessageAttribute) -> PostboxEncoder {
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        return encoder
    }

    private func decoder(_ encoder: PostboxEncoder = PostboxEncoder()) -> PostboxDecoder {
        return PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
    }

    func testReplyWireKeepsThreadPollSelectionAndDisplayQuote() throws {
        let target = MessageId(peerId: channel, namespace: Namespaces.Message.ScheduledCloud, id: .max)
        let thread = MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: 70)
        let quote = EngineMessageReplyQuote(text: "", offset: 4, entities: [], media: nil, richText: [.bold(.plain("🌱"))])
        let option = Data([0, 127, 255])
        let encoded = encoder(ReplyMessageAttribute(
            messageId: target, threadMessageId: thread, quote: quote, isQuote: false, innerSubject: .pollOption(option)
        ))
        let wire = decoder(encoded)

        XCTAssertEqual(wire.decodeInt64ForKey("i", orElse: -1), 9_223_372_032_559_808_515)
        XCTAssertEqual(wire.decodeInt64ForKey("p", orElse: -1), 8_589_934_613)
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("ti"), 300_647_710_720)
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("tp"), 4_294_967_313)
        let bytes = try XCTUnwrap(wire.decodeDataForKey("qu"))
        let quoteWire = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual(quoteWire["t"] as? String, "🌱")
        XCTAssertEqual(quoteWire["o"] as? Int, 4)
        XCTAssertFalse(wire.decodeBoolForKey("iq", orElse: true))
        XCTAssertTrue(wire.decodeNilForKey("tid"))
        XCTAssertEqual(wire.decodeDataForKey("pid"), option)

        let stored = ReplyMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.associatedMessageIds, [target])
        XCTAssertEqual(stored.threadMessageId, thread)
        XCTAssertEqual(stored.quote?.entities, [MessageTextEntity(range: 0..<2, type: .Bold)])
        XCTAssertEqual(stored.quote?.richText, [.bold(.plain("🌱"))])
        XCTAssertFalse(stored.isQuote)
        XCTAssertEqual(resentReplySubject(stored), EngineMessageReplySubject(messageId: target, quote: nil, innerSubject: .pollOption(option)))
    }

    func testReplyLegacyQuoteAndTodoPriorityWithAnIncompleteThread() {
        let old = PostboxEncoder()
        old.encodeInt64(386_547_056_641, forKey: "i")
        old.encodeInt64(11, forKey: "p")
        old.encodeInt64(300_647_710_720, forKey: "ti")
        old.encodeData(Data(#"{"t":"Legacy quote","e":[]}"#.utf8), forKey: "qu")
        old.encodeInt32(0, forKey: "tid")
        old.encodeData(Data([7]), forKey: "pid")

        let stored = ReplyMessageAttribute(decoder: decoder(old))

        XCTAssertEqual(stored.messageId, MessageId(peerId: author, namespace: Namespaces.Message.Local, id: 90))
        XCTAssertNil(stored.threadMessageId)
        XCTAssertEqual(stored.quote?.text, "Legacy quote")
        XCTAssertTrue(stored.isQuote)
        XCTAssertEqual(stored.innerSubject, .todoItem(0))
        XCTAssertEqual(resentReplySubject(stored).quote?.text, "Legacy quote")
        let wire = decoder(encoder(stored))
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("tid"), 0)
        XCTAssertTrue(wire.decodeNilForKey("pid"))
        XCTAssertNil(wire.decodeOptionalInt64ForKey("ti"))
        XCTAssertNil(wire.decodeOptionalInt64ForKey("tp"))

        let empty = ReplyMessageAttribute(decoder: decoder())
        XCTAssertNil(empty.quote)
        XCTAssertFalse(empty.isQuote)
        XCTAssertNil(empty.innerSubject)
        let emptyWire = decoder(encoder(empty))
        XCTAssertTrue(emptyWire.decodeNilForKey("qu"))
        XCTAssertTrue(emptyWire.decodeNilForKey("tid"))
        XCTAssertTrue(emptyWire.decodeNilForKey("pid"))
    }

    func testQuotedReplyKeepsAttributionWithoutCreatingAMessageReference() {
        let quote = EngineMessageReplyQuote(text: "Independent context", offset: nil, entities: [], media: nil)
        let value = QuotedReplyMessageAttribute(peerId: channel, authorName: "Hidden author", quote: quote, isQuote: false)
        let encoded = encoder(value)
        let wire = decoder(encoded)

        XCTAssertEqual(wire.decodeOptionalInt64ForKey("p"), 8_589_934_613)
        XCTAssertEqual(wire.decodeOptionalStringForKey("a"), "Hidden author")
        XCTAssertFalse(wire.decodeBoolForKey("iq", orElse: true))
        let stored = QuotedReplyMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.associatedPeerIds, [channel])
        XCTAssertTrue(stored.associatedMessageIds.isEmpty)
        XCTAssertEqual(stored.authorName, "Hidden author")
        XCTAssertEqual(stored.quote?.text, "Independent context")
        XCTAssertFalse(stored.isQuote)

        let legacy = QuotedReplyMessageAttribute(decoder: decoder())
        XCTAssertTrue(legacy.isQuote)
        XCTAssertTrue(legacy.associatedPeerIds.isEmpty)
        XCTAssertNil(legacy.authorName)
        XCTAssertNil(legacy.quote)
        let absent = decoder(encoder(legacy))
        XCTAssertTrue(absent.decodeNilForKey("p"))
        XCTAssertTrue(absent.decodeNilForKey("a"))
        XCTAssertTrue(absent.decodeNilForKey("qu"))
    }

    func testStoryReplyUsesCompactCoderAndFallbackIdentity() throws {
        let story = StoryId(peerId: channel, id: 42)
        let encoded = encoder(ReplyStoryAttribute(storyId: story))
        let wire = try XCTUnwrap(decoder(encoded).decode(StoryWire.self, forKey: "i"))
        XCTAssertEqual(wire.p, 8_589_934_613)
        XCTAssertEqual(wire.i, 42)
        XCTAssertEqual(ReplyStoryAttribute(decoder: decoder(encoded)).associatedStoryIds, [story])
        XCTAssertEqual(ReplyStoryAttribute(decoder: decoder(encoded)).associatedPeerIds, [channel])

        let old = PostboxEncoder()
        old.encode(StoryWire(p: 11, i: 7), forKey: "i")
        XCTAssertEqual(ReplyStoryAttribute(decoder: decoder(old)).storyId, StoryId(peerId: author, id: 7))
        let legacy = ReplyStoryAttribute(decoder: decoder())
        XCTAssertEqual(legacy.storyId.id, 1)
        XCTAssertEqual(legacy.storyId.peerId, PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)))
    }

    func testEphemeralMarkerEncodesCompleteAnchorAndDefaultsForPartialRecords() {
        let anchor = MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: 93)
        let encoded = encoder(EphemeralMessageAttribute(
            receiverId: 9_007_199_254_740_993, isWelcomeTemplate: true, anchorMessageId: anchor, isForwardingDisabled: true
        ))
        let wire = decoder(encoded)

        XCTAssertEqual(wire.decodeInt64ForKey("r", orElse: -1), 9_007_199_254_740_993)
        XCTAssertTrue(wire.decodeBoolForKey("w", orElse: false))
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("a.p"), 4_294_967_313)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("a.n"), 0)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("a.i"), 93)
        XCTAssertTrue(wire.decodeBoolForKey("nf", orElse: false))
        let stored = EphemeralMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.associatedPeerIds, [bot])
        XCTAssertEqual(stored.anchorMessageId, anchor)
        XCTAssertTrue(stored.isWelcomeTemplate)
        XCTAssertTrue(stored.isForwardingDisabled)

        let old = PostboxEncoder()
        old.encodeInt64(4_294_967_313, forKey: "a.p")
        old.encodeInt32(93, forKey: "a.i")
        let partial = EphemeralMessageAttribute(decoder: decoder(old))
        XCTAssertNil(partial.anchorMessageId)
        XCTAssertEqual(partial.receiverId, 0)
        XCTAssertTrue(partial.associatedPeerIds.isEmpty)
        XCTAssertFalse(partial.isWelcomeTemplate)
        XCTAssertFalse(partial.isForwardingDisabled)
        let absent = decoder(encoder(EphemeralMessageAttribute(receiverId: 0)))
        for key in ["a.p", "a.n", "a.i"] {
            XCTAssertTrue(absent.decodeNilForKey(key), key)
        }
    }

    func testEphemeralReplacementUsesStateToExposeMessageDependency() {
        let replacement = MessageId(peerId: group, namespace: Namespaces.Message.EphemeralAnchored, id: 503)
        let active = EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: replacement, receiverId: 11)
        let reverted = EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: replacement, receiverId: 11)
        XCTAssertEqual(active.associatedMessageIds, [replacement])
        XCTAssertTrue(reverted.associatedMessageIds.isEmpty)

        let encoded = encoder(reverted)
        let wire = decoder(encoded)
        XCTAssertEqual(wire.decodeInt32ForKey("s", orElse: -1), 1)
        XCTAssertEqual(wire.decodeInt64ForKey("m.p", orElse: -1), 4_294_967_313)
        XCTAssertEqual(wire.decodeInt32ForKey("m.n", orElse: -1), 8)
        XCTAssertEqual(wire.decodeInt32ForKey("m.i", orElse: -1), 503)
        XCTAssertEqual(wire.decodeInt64ForKey("r", orElse: -1), 11)
        let stored = EphemeralReplacementMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.state, .reverted)
        XCTAssertEqual(stored.replacementMessageId, replacement)
        XCTAssertEqual(stored.associatedPeerIds, [author])

        let future = PostboxEncoder()
        future.encodeInt32(99, forKey: "s")
        future.encodeInt64(4_294_967_313, forKey: "m.p")
        future.encodeInt32(503, forKey: "m.i")
        let fallback = EphemeralReplacementMessageAttribute(decoder: decoder(future))
        XCTAssertEqual(fallback.state, .active)
        XCTAssertEqual(fallback.associatedMessageIds, [replacement])
        XCTAssertTrue(fallback.associatedPeerIds.isEmpty)
    }

    func testEphemeralOutgoingCopyPreservesIdentityAndWelcomeMarker() {
        let sending = EphemeralOutgoingMessageAttribute(botPeerId: bot, randomId: .min, state: .sending, isWelcomeTemplate: true)
        let failed = sending.withUpdatedState(.failed)
        XCTAssertEqual(sending.state, .sending)
        let encoded = encoder(failed)
        let wire = decoder(encoded)
        XCTAssertEqual(wire.decodeInt64ForKey("b", orElse: -1), 72_057_594_037_927_937)
        XCTAssertEqual(wire.decodeInt64ForKey("r", orElse: 0), Int64.min)
        XCTAssertEqual(wire.decodeInt32ForKey("s", orElse: -1), 1)
        XCTAssertTrue(wire.decodeBoolForKey("w", orElse: false))
        let stored = EphemeralOutgoingMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.associatedPeerIds, [bot])
        XCTAssertEqual(stored.randomId, Int64.min)
        XCTAssertEqual(stored.state, .failed)
        XCTAssertTrue(stored.isWelcomeTemplate)

        let old = PostboxEncoder()
        old.encodeInt64(11, forKey: "b")
        old.encodeInt32(-5, forKey: "s")
        let fallback = EphemeralOutgoingMessageAttribute(decoder: decoder(old))
        XCTAssertEqual(fallback.associatedPeerIds, [author])
        XCTAssertEqual(fallback.randomId, 0)
        XCTAssertEqual(fallback.state, .sending)
        XCTAssertFalse(fallback.isWelcomeTemplate)
    }

    func testReplyThreadWirePreservesLatestUserOrderAndOptionalReadBounds() {
        let value = ReplyThreadMessageAttribute(count: 12, latestUsers: [author, bot, author], commentsPeerId: channel, maxMessageId: 51, maxReadMessageId: 44)
        let encoded = encoder(value)
        let wire = decoder(encoded)
        XCTAssertEqual(wire.decodeInt32ForKey("c", orElse: -1), 12)
        XCTAssertEqual(wire.decodeInt64ArrayForKey("u"), [11, 72_057_594_037_927_937, 11])
        XCTAssertEqual(wire.decodeOptionalInt64ForKey("cp"), 8_589_934_613)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("mm"), 51)
        XCTAssertEqual(wire.decodeOptionalInt32ForKey("mrm"), 44)
        let stored = ReplyThreadMessageAttribute(decoder: decoder(encoded))
        XCTAssertEqual(stored.associatedPeerIds, [author, bot, author])
        XCTAssertEqual(stored.commentsPeerId, channel)
        XCTAssertEqual(stored.maxMessageId, 51)
        XCTAssertEqual(stored.maxReadMessageId, 44)

        let missing = ReplyThreadMessageAttribute(decoder: decoder())
        XCTAssertEqual(missing.count, 0)
        XCTAssertTrue(missing.latestUsers.isEmpty)
        let absent = decoder(encoder(missing))
        for key in ["cp", "mm", "mrm"] {
            XCTAssertTrue(absent.decodeNilForKey(key), key)
        }
    }

    func testForwardAttributesUseIndependentSourceCountTimestampAndPrivacyKeys() {
        let source = MessageId(peerId: channel, namespace: Namespaces.Message.ScheduledCloud, id: 144)
        let sourceEncoded = encoder(ForwardSourceInfoAttribute(messageId: source))
        let sourceWire = decoder(sourceEncoded)
        XCTAssertEqual(sourceWire.decodeInt64ForKey("p", orElse: 0), 8_589_934_613)
        XCTAssertEqual(sourceWire.decodeInt32ForKey("n", orElse: -1), 3)
        XCTAssertEqual(sourceWire.decodeInt32ForKey("i", orElse: -1), 144)
        XCTAssertEqual(ForwardSourceInfoAttribute(decoder: decoder(sourceEncoded)).messageId, source)

        let count = encoder(ForwardCountMessageAttribute(count: 21))
        XCTAssertEqual(decoder(count).decodeInt32ForKey("c", orElse: -1), 21)
        XCTAssertEqual(ForwardCountMessageAttribute(decoder: decoder(count)).count, 21)
        let timestamp = encoder(ForwardVideoTimestampAttribute(timestamp: 37))
        XCTAssertEqual(decoder(timestamp).decodeInt32ForKey("timestamp", orElse: -1), 37)
        XCTAssertEqual(ForwardVideoTimestampAttribute(decoder: decoder(timestamp)).timestamp, 37)

        let options = encoder(ForwardOptionsMessageAttribute(hideNames: true, hideCaptions: false))
        let optionsWire = decoder(options)
        XCTAssertEqual(optionsWire.decodeOptionalBoolForKey("hideNames"), true)
        XCTAssertEqual(optionsWire.decodeOptionalBoolForKey("hideCaptions"), false)
        let legacy = PostboxEncoder()
        legacy.encodeBool(true, forKey: "hideCaptions")
        let decoded = ForwardOptionsMessageAttribute(decoder: decoder(legacy))
        XCTAssertFalse(decoded.hideNames)
        XCTAssertTrue(decoded.hideCaptions)
    }

    func testReplyInnerSubjectJSONDiscriminantsAndUnknownTodoFallback() throws {
        let todo = try JSONEncoder().encode(EngineMessageReplyInnerSubject.todoItem(-7))
        let poll = try JSONEncoder().encode(EngineMessageReplyInnerSubject.pollOption(Data([0, 127, 255])))
        let todoWire = try XCTUnwrap(JSONSerialization.jsonObject(with: todo) as? [String: Any])
        let pollWire = try XCTUnwrap(JSONSerialization.jsonObject(with: poll) as? [String: Any])

        XCTAssertEqual(todoWire["t"] as? Int, 0)
        XCTAssertEqual(todoWire["v"] as? Int, -7)
        XCTAssertEqual(pollWire["t"] as? Int, 1)
        XCTAssertEqual(pollWire["v"] as? String, "AH//")
        XCTAssertEqual(try JSONDecoder().decode(EngineMessageReplyInnerSubject.self, from: todo), .todoItem(-7))
        XCTAssertEqual(try JSONDecoder().decode(EngineMessageReplyInnerSubject.self, from: poll), .pollOption(Data([0, 127, 255])))
        let unknown = Data(#"{"t":99,"v":21}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(EngineMessageReplyInnerSubject.self, from: unknown), .todoItem(21))
    }
}
