import XCTest
@testable import TelegramCore

final class EngineMessageHistoryTests: XCTestCase {
    func testStoredIdBoundsAreHalfOpenAndNeverWrap() {
        XCTAssertNil(storedMessageBounds(Int32.min ..< Int32.min))
        XCTAssertNil(storedMessageBounds(-2 ..< 0))
        XCTAssertNil(storedMessageBounds(2 ..< 2))
        XCTAssertEqual(storedMessageBounds(1 ..< 2), 1 ... 1)
        XCTAssertEqual(storedMessageBounds(-2 ..< Int32.max), 0 ... (Int32.max - 1))
    }

    func testUnseenCursorIsExclusive() {
        XCTAssertEqual(unseenMessageStart(after: nil), 1)
        XCTAssertEqual(unseenMessageStart(after: 43), 44)
        XCTAssertEqual(unseenMessageStart(after: Int32.max - 1), Int32.max)
        XCTAssertNil(unseenMessageStart(after: .max))
    }

    func testLocalMessagesKeepAuthorFlagsAndContent() {
        let peer = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(10))
        let account = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
        let entities = TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 1, type: .Bold)])
        let incoming = EngineLocalMessage(peerId: peer, threadId: 4, timestamp: 10, authorId: peer, flags: [.Incoming], text: "a", attributes: [entities]).message
        XCTAssertEqual(incoming.authorId, peer)
        XCTAssertEqual(incoming.threadId, 4)
        XCTAssertEqual(incoming.flags, [.Incoming])
        XCTAssertEqual(incoming.text, "a")
        XCTAssertTrue(incoming.attributes.first as? TextEntitiesMessageAttribute === entities)
        guard case let .Partial(id, namespace) = incoming.id else { return XCTFail() }
        XCTAssertEqual(id, peer)
        XCTAssertEqual(namespace, Namespaces.Message.Local)
        let outgoing = EngineLocalMessage(peerId: peer, id: 42, timestamp: 11, authorId: account, flags: [.Unsent], groupingKey: 8, media: [.unsupported(TelegramMediaUnsupported())]).message
        XCTAssertEqual(outgoing.authorId, account)
        XCTAssertEqual(outgoing.flags, [.Unsent])
        XCTAssertEqual(outgoing.groupingKey, 8)
        XCTAssertTrue(outgoing.media.first is TelegramMediaUnsupported)
        guard case let .Id(fixed) = outgoing.id else { return XCTFail() }
        XCTAssertEqual(fixed, EngineMessage.Id(peerId: peer, namespace: Namespaces.Message.Local, id: 42))
    }
}
